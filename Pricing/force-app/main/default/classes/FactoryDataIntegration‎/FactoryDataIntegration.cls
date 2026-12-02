public with sharing class FactoryDataIntegration {
	public static void convertSObject(
		SObject sobjectType, String service, List<DataIntegrationFields.FieldData> fieldDataList,
		List<DataIntegrationFields.Response> responseList, List<SObject> listToUpsert, List<String> externalIdList
	) {
		String sobjectName = String.valueOf(sobjectType.getSObjectType());
		Type t = Type.forName('DataIntegrationFields.' + sobjectName.replaceAll('__c|__mdt|__|_', '') + service + 'Data');

		if (t == null) throw new FactoryDataIntegrationException('Invalid defaults class.');

		DataIntegrationFields.FieldData defaults = (DataIntegrationFields.FieldData) t.newInstance();

		Set<String> accountExtIds = new Set<String>();
		Set<String> paymentTermExtIds = new Set<String>();
		Set<String> distCenterExtIds = new Set<String>();
		Set<String> addressExtIds = new Set<String>();

		if (sobjectName == 'Order' && service == 'IN') {
			for (DataIntegrationFields.FieldData item : fieldDataList) {
				DataIntegrationFields.OrderINData ordData = (DataIntegrationFields.OrderINData) item;
				if (String.isNotBlank(ordData.accountExternalId)) accountExtIds.add(ordData.accountExternalId);
				if (String.isNotBlank(ordData.paymentTermExternalId)) paymentTermExtIds.add(ordData.paymentTermExternalId);
				if (String.isNotBlank(ordData.distributionCenterExternalId)) distCenterExtIds.add(ordData.distributionCenterExternalId);
				if (String.isNotBlank(ordData.addressExternalId)) addressExtIds.add(ordData.addressExternalId);
			}
		}

		Set<String> validAccounts = getValidExternalIds('Account', accountExtIds);
		Set<String> validPaymentConds = getValidExternalIds('Payment_Term__c', paymentTermExtIds);
		Set<String> validDistCenters = getValidExternalIds('Distribution_Center__c', distCenterExtIds);
		Set<String> validAddress = getValidExternalIds('Address', addressExtIds);

		for (DataIntegrationFields.FieldData obj : fieldDataList) {
			externalIdList.add(obj.getExternalId());

			if (sobjectName == 'Order' && service == 'IN') {
				DataIntegrationFields.OrderINData ordData = (DataIntegrationFields.OrderINData) obj;
				String lookupError = validateOrderLookups(ordData, validAccounts, validPaymentConds, validDistCenters, validAddress);

				if (String.isNotBlank(lookupError)) {
					DataIntegrationFields.ResponseParent errResp = new DataIntegrationFields.ResponseParent();
					errResp.error(ordData.id, ordData.externalId, lookupError, 'Order');
					responseList.add(errResp);
					continue;
				}
			}

			validateObject(
				defaults.getFieldId(), defaults.getFieldKey(), obj.deserialize(), listToUpsert, responseList, defaults.getRequiredFields()
			);
		}
	}

	private static String validateOrderLookups(
		DataIntegrationFields.OrderINData ordData,
		Set<String> validAccounts,
		Set<String> validPaymentConds,
		Set<String> validDistCenters,
		Set<String> validAddress
	) {
		List<String> errors = new List<String>();
		Map<String, String> messages = getErrorMessages();

		if (String.isBlank(ordData.accountExternalId) || !validAccounts.contains(ordData.accountExternalId)) {
			errors.add(messages.get('ACCOUNT_NOT_FOUND') + ' (' + ordData.accountExternalId + ')');
		}
		if (String.isBlank(ordData.paymentTermExternalId) || !validPaymentConds.contains(ordData.paymentTermExternalId)) {
			errors.add(messages.get('PAYMENT_TERM_NOT_FOUND') + ' (' + ordData.paymentTermExternalId + ')');
		}
		if (String.isBlank(ordData.distributionCenterExternalId) || !validDistCenters.contains(ordData.distributionCenterExternalId)) {
			errors.add(messages.get('DISTRIBUTION_CENTER_NOT_FOUND') + ' (' + ordData.distributionCenterExternalId + ')');
		}
		if (String.isBlank(ordData.addressExternalId) || !validAddress.contains(ordData.addressExternalId)){
			errors.add(messages.get('ADDRESS_NOT_FOUND') + ' (' + ordData.addressExternalId + ')');
		}

		return String.join(errors, ' | ');
	}

	@TestVisible
	private static void validateObject(
		String fieldId, String fieldKey, SObject data, List<SObject> listToUpsert,
		List<DataIntegrationFields.Response> responseList, List<String> requiredField
	) {
		DataIntegrationFields.Response response = new DataIntegrationFields.Response();

		if (responseList instanceOf List<DataIntegrationFields.ResponseParent>)
			response = new DataIntegrationFields.ResponseParent();
		response.hasError = false;

		for (String field : requiredField) {
			if (IntegrationUtils.checkEmptyString((Object)data.get(field))) {
				if (String.isNotEmpty((String)data.get(fieldId))) {
					response.error(
						(String)data.get(fieldId),
						(String)data.get(fieldKey),
						'[!] Valor inválido para o campo obrigatório => ' + field + ' [!]',
						String.valueOf(listToUpsert.getSObjectType())
					);
				} else {
					response.error(
						(String)data.get(fieldKey),
						'[!] Valor inválido para o campo obrigatório => ' + field + ' [!]',
						String.valueOf(listToUpsert.getSObjectType())
					);
				}
				break;
			}
		}

		if (!response.hasError) listToUpsert.add(data);
		else responseList.add(response);
	}

	public static void convertSObjectChild(
		SObject sObj, String service, List<DataIntegrationFields.FieldDataChild> fieldDataList,
		Map<String, List<DataIntegrationFields.Response>> responseMap, List<SObject> listToUpsert
	) {
		String sObjectName = String.valueOf(sObj.getSObjectType());
		Type classType = Type.forName('DataIntegrationFields.' + sObjectName.replaceAll('__c|__mdt|__|_', '') + service + 'Data');
		Map<String, String> messages = getErrorMessages();
		
		if (classType == null) throw new FactoryDataIntegrationException('[!] Invalid defaults class. [!]');

		DataIntegrationFields.FieldDataChild defaults = (DataIntegrationFields.FieldDataChild) classType.newInstance();

		// Pré-carrega os Produtos (Product2) válidos em lote
		Set<String> productExtIds = new Set<String>();
		if (sObjectName == 'OrderItem' && service == 'IN') {
			for (DataIntegrationFields.FieldDataChild item : fieldDataList) {
				DataIntegrationFields.OrderItemINData itemData = (DataIntegrationFields.OrderItemINData) item;
				if (String.isNotBlank(itemData.productExternalId)) productExtIds.add(itemData.productExternalId);
			}
		}
		Set<String> validProducts = getValidExternalIds('Product2', productExtIds);

		for (DataIntegrationFields.FieldDataChild obj : fieldDataList) {
			if (sObjectName == 'OrderItem' && service == 'IN') {
				DataIntegrationFields.OrderItemINData itemData = (DataIntegrationFields.OrderItemINData) obj;
				if (String.isBlank(itemData.productExternalId) || !validProducts.contains(itemData.productExternalId)) {
					DataIntegrationFields.Response errResp = new DataIntegrationFields.Response();
					errResp.error(
						itemData.id,
						itemData.externalId,
						messages.get('PRODUCT_NOT_FOUND') + ' (' + itemData.productExternalId + ')',
						'OrderItem'
					);
					if (!responseMap.containsKey(obj.getParentKey())) {
						responseMap.put(obj.getParentKey(), new List<DataIntegrationFields.Response>());
					}
					responseMap.get(obj.getParentKey()).add(errResp);
					continue;
				}
			}

			SObject deserializedObject = obj.deserialize();
			String deserializedKey = (String)deserializedObject.get(defaults.getFieldId());
			String fieldKey = String.isNotEmpty(deserializedKey) ? defaults.getFieldId() : defaults.getFieldExternal();

			validateObjectChild(
				obj, fieldKey, deserializedObject, listToUpsert, defaults.getRequiredFields(), responseMap
			);
		}
	}

	@TestVisible
	private static void validateObjectChild(
		DataIntegrationFields.FieldDataChild obj, String fieldKey, SObject data, List<SObject> listToUpsert,
		List<String> requiredField, Map<String, List<DataIntegrationFields.Response>> responseMap
	) {
		DataIntegrationFields.Response response = new DataIntegrationFields.Response();
		response.hasError = false;

		for (String field : requiredField) {
			if (IntegrationUtils.checkEmptyString((Object)data.get(field))) {
				response.error(
					(String)data.get(fieldKey),
					'[!] Valor inválido para o campo obrigatório => ' + field + ' [!]',
					String.valueOf(listToUpsert.getSObjectType())
				);
				break;
			}
		}

		if (!response.hasError) listToUpsert.add(data);
		else {
			if (!responseMap.containsKey(obj.getParentKey()))
				responseMap.put(obj.getParentKey(), new List<DataIntegrationFields.Response>());
			responseMap.get(obj.getParentKey()).add(response);
		}
	}

	private static Set<String> getValidExternalIds(String sobjectApiName, Set<String> externalIds) {
    Set<String> validIds = new Set<String>();
    if (externalIds == null || externalIds.isEmpty()) return validIds;

    try {
        String query = 'SELECT ExternalId__c FROM ' + sobjectApiName + ' WHERE ExternalId__c IN :externalIds';
        for (SObject record : Database.query(query)) {
            validIds.add((String) record.get('ExternalId__c'));
        }
    } catch (Exception ex) {
        System.debug('[!] getValidExternalIds falhou para ' + sobjectApiName + ': ' + ex.getMessage());
    }
    return validIds;
}

	public class FactoryDataIntegrationException extends Exception {}

	private static Map<String, String> getErrorMessages() {
		return new Map<String, String>{
			'ACCOUNT_NOT_FOUND' => '[!] Cliente não encontrado para o código ERP informado. [!]',
			'PRODUCT_NOT_FOUND' => '[!] Produto não encontrado para o código ERP informado. [!]',
			'PAYMENT_TERM_NOT_FOUND' => '[!] Condição de Pagamento não encontrada para o código informado. [!]',
			'DISTRIBUTION_CENTER_NOT_FOUND' => '[!] Centro de Distribuição não encontrado para o código informado. [!]',
			'ADDRESS_NOT_FOUND' => '[!] Endereço não encontrado para o código informado [!]'
		};
	}
}