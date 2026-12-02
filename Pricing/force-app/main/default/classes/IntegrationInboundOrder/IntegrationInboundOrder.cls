@RestResource(urlMapping='/upsertOrder/*')
global with sharing class IntegrationInboundOrder {

	public static Boolean isInboundContext = false;

	@HttpPost
	global static void doPost(List<DataIntegrationFields.OrderINData> orderRequestList) {

		//Desativa as triggers
		OrderHandler.disableTriggers(new Set<SObjectType>{
			Order.SObjectType,
			OrderItem.SObjectType,
			Account.SObjectType
		});

		SavePoint savePoint = Database.setSavePoint();
		RestResponse response = RestContext.response;

		isInboundContext = true;

		List<Order> orderToUpsertList = new List<Order>();
		List<String> orderExternalIdList = new List<String>();
		Map<String, String> orderExternalIdToOrderItem = new Map<String, String>();
		List<DataIntegrationFields.ResponseParent> orderResponseList = new List<DataIntegrationFields.ResponseParent>();
		Map<String, List<DataIntegrationFields.Response>> orderItemResponseList = new Map<String, List<DataIntegrationFields.Response>>();
		List<DataIntegrationFields.OrderItemINData> orderItemToUpsertList = new List<DataIntegrationFields.OrderItemINData>();
		String integrationLogId;

		try {
			orderItemToUpsertList = fillOrderItemListToUpsert(orderRequestList, orderExternalIdToOrderItem);

			FactoryDataIntegration.convertSObject(
				new Order(),
				'IN',
				orderRequestList,
				orderResponseList,
				orderToUpsertList,
				orderExternalIdList
			);

			if (!orderToUpsertList.isEmpty()) {
				IntegrationUtils.upsertRecords(
					Database.upsert(orderToUpsertList, Order.Fields.ExternalId__c, false),
					orderResponseList,
					orderToUpsertList,
					Order.Fields.ExternalId__c
				);
			}

			Boolean hasDeleted = deletedOrderItem(orderRequestList, orderItemToUpsertList, false);

			if (!orderItemToUpsertList.isEmpty()) {
				upsertOrderItem(orderItemToUpsertList, orderExternalIdToOrderItem, orderItemResponseList);
			}

			Boolean hasAnyError = fillResponseList(orderResponseList, orderItemResponseList);

			Integer statusCode = hasAnyError ? 400 : 200;
			if (response != null) {
				response.addHeader('Content-Type', 'application/json');
				response.responseBody = Blob.valueOf(JSON.serialize(orderResponseList));
				response.statusCode = statusCode;
			}

			String errorMessage = hasAnyError ? getErrors(orderResponseList) : '';
			integrationLogId = IntegrationLog.createLog(
				'Order',
				orderExternalIdList,
				'Inbound',
				JSON.serialize(orderRequestList),
				JSON.serialize(orderResponseList),
				errorMessage,
				System.Url.getOrgDomainUrl().toExternalForm() + '/services/apexrest/upsertOrder',
				statusCode,
				hasAnyError,
				hasDeleted
			);
		} catch (Exception ex) {
			Database.rollback(savePoint);
			if (response != null) {
				response.addHeader('Content-Type', 'application/json');
				response.responseBody = Blob.valueOf(JSON.serialize(new Map<String, Object>{
					'hasError' => true,
					'errorMessage' => ex.getMessage()
				}));
				response.statusCode = 400;
			}
		} finally {
			if (String.isBlank(integrationLogId) || orderToUpsertList.isEmpty()) {
				isInboundContext = false;
			}
		}

		if (!String.isBlank(integrationLogId) && !orderToUpsertList.isEmpty()) {
			try {
				updateOrderWithIntegrationLogId(orderToUpsertList, integrationLogId, 'IN');
			} finally {
				isInboundContext = false;
			}
		}
		
		//Ativa as triggers
		OrderHandler.enableTriggers(new Set<SObjectType>{
			Order.SObjectType,
			OrderItem.SObjectType,
			Account.SObjectType
		});
	}

	@HttpGet
	global static List<Order> getOrders() {
		RestResponse response = RestContext.response;
		List<Order> orders = [SELECT Id, ExternalId__c, Status, AccountId FROM Order LIMIT 10];

		if (response != null) {
			response.responseBody = Blob.valueOf(JSON.serialize(orders));
			response.statusCode = 200;
		}
		return orders;
	}

	public static List<DataIntegrationFields.OrderItemINData> fillOrderItemListToUpsert(
		List<DataIntegrationFields.OrderINData> orderRequestList,
		Map<String, String> orderExternalIdToOrderItemMap
	) {
		List<DataIntegrationFields.OrderItemINData> orderItemToUpsertList = new List<DataIntegrationFields.OrderItemINData>();

		for (DataIntegrationFields.OrderINData order : orderRequestList) {
			if (order.orderItemList != null) {
				for (DataIntegrationFields.OrderItemINData orderItemData : order.orderItemList) {
					orderExternalIdToOrderItemMap.put(orderItemData.externalId, order.externalId);
					orderItemData.orderExternalId = order.externalId;
				}
				orderItemToUpsertList.addAll(order.orderItemList);
			}
		}
		return orderItemToUpsertList;
	}

	public static void upsertOrderItem(
		List<DataIntegrationFields.OrderItemINData> orderItemRequestList,
		Map<String, String> orderExternalIdToOrderItem,
		Map<String, List<DataIntegrationFields.Response>> orderItemResponseList
	) {
		List<OrderItem> orderItemToUpsertList = new List<OrderItem>();

		FactoryDataIntegration.convertSObjectChild(
			new OrderItem(), 'IN', orderItemRequestList, orderItemResponseList, orderItemToUpsertList
		);

		if (!orderItemToUpsertList.isEmpty()) {
			IntegrationUtils.upsertChildRecords(
				Database.upsert(orderItemToUpsertList, OrderItem.Fields.ExternalId__c, false),
				orderItemResponseList,
				orderItemToUpsertList,
				orderExternalIdToOrderItem,
				OrderItem.Fields.ExternalId__c
			);
		}
	}

	public static Boolean deletedOrderItem(
		List<DataIntegrationFields.OrderINData> orderRequestList,
		List<DataIntegrationFields.OrderItemINData> orderItemRequestList,
		Boolean willDeleted
	) {
		List<OrderItem> deleteOrderItemList = new List<OrderItem>();
		List<OrderItem> updateOrderItemList = new List<OrderItem>();
		Set<String> orderItemExternalIdSet = new Set<String>();
		Set<String> orderExternalIdSet = new Set<String>();

		for (DataIntegrationFields.OrderINData ord : orderRequestList) {
			if (String.isNotBlank(ord.externalId)) {
				orderExternalIdSet.add(ord.externalId);
			}
		}

		for (DataIntegrationFields.OrderItemINData orderItemData : orderItemRequestList) {
			if (String.isNotBlank(orderItemData.externalId)) {
				orderItemExternalIdSet.add(orderItemData.externalId);
			}
		}

		if (orderExternalIdSet.isEmpty()) return false;

		for (OrderItem orderItem : [
			SELECT Id, DeletedProduct__c
			  FROM OrderItem
			WHERE ExternalId__c NOT IN :orderItemExternalIdSet
			   AND Order.ExternalId__c IN :orderExternalIdSet
			   AND DeletedProduct__c = false
		]) {
			if (willDeleted) {
				deleteOrderItemList.add(orderItem);
			} else {
				orderItem.DeletedProduct__c = true;
				updateOrderItemList.add(orderItem);
			}
		}

		if (!deleteOrderItemList.isEmpty()) delete deleteOrderItemList;
		if (!updateOrderItemList.isEmpty()) update updateOrderItemList;

		return (!deleteOrderItemList.isEmpty() || !updateOrderItemList.isEmpty());
	}

	public static Boolean fillResponseList(
		List<DataIntegrationFields.ResponseParent> orderResponseList,
		Map<String, List<DataIntegrationFields.Response>> orderItemResponseList
	) {
		Boolean hasAnyError = false;

		for (DataIntegrationFields.ResponseParent response : orderResponseList) {
			response.items = new List<DataIntegrationFields.Response>();

			if (orderItemResponseList.containsKey(response.externalId)) {
				response.items.addAll(orderItemResponseList.get(response.externalId));
			} else if (orderItemResponseList.containsKey(response.salesforceId)) {
				response.items.addAll(orderItemResponseList.get(response.salesforceId));
			}

			if (response.hasError) {
				hasAnyError = true;
			} else {
				for (DataIntegrationFields.Response responseItems : response.items) {
					if (responseItems.hasError) {
						hasAnyError = true;
						break;
					}
				}
			}
		}
		return hasAnyError;
	}

	public static String getErrors(List<DataIntegrationFields.ResponseParent> orderResponseList) {
		String errorMessage = '';

		for (DataIntegrationFields.ResponseParent orderResponse : orderResponseList) {
			Boolean hasError = orderResponse.hasError;
			String currentErrorMessage = '';

			if (orderResponse.hasError && String.isNotBlank(orderResponse.errorMessage)) {
				errorMessage += orderResponse.errorMessage + '. ';
			}

			if (orderResponse.items != null) {
				for (DataIntegrationFields.Response item : orderResponse.items) {
					if (item.hasError) {
						errorMessage += item.errorMessage + '. ';
						currentErrorMessage += item.errorMessage + '. ';
						hasError = true;
					}
				}
			}

			orderResponse.hasError = hasError;
			if (String.isNotBlank(currentErrorMessage)) {
				orderResponse.errorMessage = String.isBlank(orderResponse.errorMessage)
					? currentErrorMessage
					: orderResponse.errorMessage + '. ' + currentErrorMessage;
			}
		}
		return errorMessage;
	}

	public static void updateOrderWithIntegrationLogId(List<Order> orderList, String integrationLogId, String integrationType) {
		try {
			List<Order> orderUpdateList = new List<Order>();

			for (Order order : [SELECT Id, IntegrationLogInbound__c, IntegrationLogOutbound__c FROM Order WHERE Id IN :orderList]) {
				if (integrationType == 'IN') {
					order.IntegrationLogInbound__c = integrationLogId;
				} else {
					order.IntegrationLogOutbound__c = integrationLogId;
				}
				orderUpdateList.add(order);
			}

			if (!orderUpdateList.isEmpty()) update orderUpdateList;
		} catch (Exception ex) {
			System.debug('[!] Update Order With Log Id => ' + ex.getMessage() + ' [!]');
		}
	}

	public class CustomException extends Exception {}
}