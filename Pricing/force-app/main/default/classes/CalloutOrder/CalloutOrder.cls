public with sharing class CalloutOrder extends BaseTriggerHandler{
	public static DataIntegrationFields.CalloutResponse executeCalloutOrder(List<String> orderIdList) {

		if (orderIdList.isEmpty()) return new DataIntegrationFields.CalloutResponse('[!] Lista de Order Id Vazia! [!]');

		List<Order> sendOrderList;
		DataIntegrationFields.CalloutResponse calloutResponse;
		AccessTokenLog accessTokenLog = new AccessTokenLog();
		IntegrationSettings integrationSetting;
		HttpResponse response;
		String payload;
		
		try {
			integrationSetting = handlerAccessToken(accessTokenLog);

			Map<String, String> headersMap = fillHeader(integrationSetting);
			sendOrderList = getOrders(orderIdList);
			payload = JSON.serialize(new DataIntegrationFields.RequestList( fillOrderRequestList(sendOrderList) ));

			response = IntegrationUtils.executeCallout(
				integrationSetting.endpoint,
				payload,
				headersMap,
				'POST',
				Integer.valueOf(integrationSetting.timeout)
			);

			calloutResponse = fillCalloutResponse(response);
		}
		catch (Exception ex) {
			System.debug('[!] Exception Integration => ' + ex.getMessage() + ' [!]');
			return new DataIntegrationFields.CalloutResponse('[!] ' + ex.getMessage() + ' - ' + ex.getStackTraceString() + ' [!]');
		}
		

		try {
			List<String> externalIdList = new List<String>();
			for (Order order : sendOrderList) externalIdList.add(order.ExternalId__c);

			String errorMessage = handlerError(calloutResponse);
			String integrationLogId = IntegrationLog.createLog(
				'Order',
				externalIdList,
				'Outbound',
				response.getBody(),
				payload,
				errorMessage,
				integrationSetting.endpoint,
				response.getStatusCode(),
				calloutResponse.hasError,
				false
			);

			if (!String.isBlank(accessTokenLog.response)) {
				createTokenLog(accessTokenLog.response, accessTokenLog.payload, accessTokenLog.endpoint, 200, '');
			}

			if (integrationSetting.hasUpdateAccessToken) {
				updateIntegrationSetting(integrationSetting);
			}

			updateSObjectWithIntegrationLogId(sendOrderList, integrationLogId, 'OUT');
		}
		catch (Exception ex) {
			System.debug('[!] Exception Integration Log => ' + ex.getMessage() + ' - ' + ex.getStackTraceString()+' [!]');
		}

		return calloutResponse;
	}

	public static List<Order> getOrders(List<String> orderIdList) {
		return [
			SELECT	Id, ExternalId__c, Status, EffectiveDate, Account.ExternalId__c, Pricebook2.ExternalId__c, Payment_Term__r.ExternalId__c,
					Distribution_Center__r.ExternalId__c, Shipping_Method__c, Address__r.ExternalId__c, Delivery_Date__c,
					(
						SELECT Id, ExternalId__c, Quantity, UnitPrice,
							   Order.ExternalId__c, Product2.ExternalId__c, PricebookEntry.ExternalId__c
						  FROM OrderItems
						 WHERE DeletedProduct__c = false // Se Precisar Apenas dos Deletados
					)
			  FROM	Order
			 WHERE	Id IN: orderIdList
		];
	}

	public static IntegrationSettings handlerAccessToken(AccessTokenLog accessTokenLog) {
		IntegrationSetting__c settingRecord = [
			SELECT Id, AccessTokenTime__c, Timeout__c,
				   EndpointAccessToken__c, AccessToken__c, Endpoint__c, ClientId__c,
				   ClientSecret__c, User__c, Password__c, Method__c, LastAccessTokenTime__c
			  FROM IntegrationSetting__c
			 WHERE Name = 'WebAPI'
			 LIMIT 1
		];
		IntegrationSettings integrationSetting = new IntegrationSettings(settingRecord);
		Decimal lastTime = integrationSetting.lastAccessTokenTime;

		if (lastTime != null && datetime.now().getTime() < (lastTime + integrationSetting.accessTokenTime)) {
			return integrationSetting;
		}

		return getAccessToken(integrationSetting, accessTokenLog);
	}

	public static IntegrationSettings getAccessToken(IntegrationSettings integrationSetting, AccessTokenLog accessTokenLog) {
		if (String.isBlank(integrationSetting.endpointAccessToken)) {
			throw new CustomException('[!] EndpointAccessToken__c não configurado para o registro WebAPI em IntegrationSetting__c. [!]');
		}
		if (integrationSetting.timeout == null) {
			throw new CustomException('[!] Timeout__c não configurado para o registro WebAPI em IntegrationSetting__c. [!]');
		}

		String body = '' +
			'grant_type=client_credentials'+
			'&client_id=' + integrationSetting.clientId +
			'&client_secret=' + integrationSetting.clientSecret;
		String endpoint = integrationSetting.endpointAccessToken + '?' + body;

		HttpRequest request = new HttpRequest();
		request.setMethod('POST');
		request.setTimeout(Integer.valueOf(integrationSetting.timeout));
		request.setEndpoint(endpoint);

		HttpResponse response = (new Http()).send(request);

		Map<String, Object> responseAccessToken =
			(Map<String, Object>)JSON.deserializeUntyped(response.getBody());

		if (response.getStatusCode() != 200 && response.getStatusCode() != 201) {
			String errorMessage = '' +
				'Get Access Token Error => ' +
				response.getStatusCode() + ' | ' +
				response.getStatus() + ' | ' +
				(String)responseAccessToken.get('error') + ' | ' +
				(String)responseAccessToken.get('error_description');

			createTokenLog(
				response.getBody(),
				'',
				endpoint,
				response.getStatusCode(),
				errorMessage
			);

			throw new CustomException(errorMessage);
		}

		String accessToken = (String)responseAccessToken.get('access_token');
		integrationSetting.changeAccessTokenTime(datetime.now().getTime(), accessToken);
		accessTokenLog.response = response.getBody();
		accessTokenLog.payload = endpoint;
		accessTokenLog.endpoint = integrationSetting.endpointAccessToken;
		accessTokenLog.statusCode = 200;

		return integrationSetting;
	}

	public static void createTokenLog(String response, String payload, String endpoint, Integer statusCode, String errorMessage) {
		IntegrationLog.createLog(
			'Order Access Token',
			new List<String>(),
			'Outbound',
			response,
			payload,
			errorMessage,
			endpoint,
			statusCode,
			(statusCode != 200),
			false
		);
	}

	public static Map<String, String> fillHeader(IntegrationSettings integrationSetting) {
		return new Map<String, String>{
			'Content-Type' => 'application/json',
			'Authorization' => 'Bearer ' + integrationSetting.accessToken
		};
	}

	public static List<DataIntegrationFields.OrderParameters> fillOrderRequestList(List<Order> orderList) {
		List<DataIntegrationFields.OrderParameters> orderRequestList = new List<DataIntegrationFields.OrderParameters>();

		for (Order order : orderList) {
			orderRequestList.add(new DataIntegrationFields.OrderParameters(order));
		}

		return orderRequestList;
	}

	public static DataIntegrationFields.CalloutResponse fillCalloutResponse(HttpResponse response) {
		try {
			if (response.getStatusCode() != 200 && response.getStatusCode() != 201) {
				throw new CustomException('[!] Request Failled [!]');
			}

			Boolean hasError = false;

			List<DataIntegrationFields.ResponseParametersWrapper> responseParameters =
			(List<DataIntegrationFields.ResponseParametersWrapper>) JSON.deserialize(
				response.getBody(), 
				List<DataIntegrationFields.ResponseParametersWrapper>.class
			);

			for (DataIntegrationFields.ResponseParametersWrapper responseParameter : responseParameters) {
				if (responseParameter.hasError) hasError = true;
			}

			return new DataIntegrationFields.CalloutResponse(responseParameters, hasError);
		}
		catch (Exception ex) {
			return new DataIntegrationFields.CalloutResponse(
				'[!] Exception ' + response.getStatus() + '. ' + ex.getMessage() + '. \n' + response.getBody() + ' [!]'
			);
		}
	}

	public static String handlerError(DataIntegrationFields.CalloutResponse calloutResponse) {
		if (!calloutResponse.hasError) return '';

		String errorMessage = '';

		if (calloutResponse.parsedResponses != null) {
			for (DataIntegrationFields.ResponseParametersWrapper response : calloutResponse.parsedResponses) {
				if (response.hasError) {
					errorMessage += (response.externalId != null ? response.externalId + ' => ' : '') + response.errorMessage + '\n';
				}

				if (response.items != null) {
					for (DataIntegrationFields.ResponseParametersWrapper item : response.items) {
						if (item.hasError) {
							errorMessage += (item.externalId != null ? item.externalId + ' => ' : '') + item.errorMessage + '\n';
						}
					}
				}
			}
		}
		else errorMessage = calloutResponse.errorMessage;

		return errorMessage;
	}

	public static void callErrorTreatment() {
		System.debug('[!] callErrorTreatment [!]');
	}
	public static void callSuccessTreatment() {
		System.debug('[!] callSuccessTreatment [!]');
	}

	public static void updateSObjectWithIntegrationLogId(List<SObject> sobjectList, String integrationLogId, String integrationType) {
		if (sobjectList.isEmpty()) return;

		List<SObject> sobjectUpdateList = new List<SObject>();
		String sobjectName = sobjectList[0].getSObjectType().getDescribe().getName();

		String query = 'SELECT Id, IntegrationLogInbound__c, IntegrationLogOutbound__c FROM ' + sobjectName + ' WHERE Id IN: sobjectList';

		for (SObject sobj : Database.query(query)) {
			if (integrationType == 'IN') sobj.put('IntegrationLogInbound__c', integrationLogId);
			else sobj.put('IntegrationLogOutbound__c', integrationLogId);

			sobjectUpdateList.add(sobj);
		}

		if (!sobjectUpdateList.isEmpty()) update sobjectUpdateList;
	}

	public static void updateIntegrationSetting(IntegrationSettings integrationSetting) {
		IntegrationSetting__c updateIntegrationSetting = new IntegrationSetting__c(
			Id = integrationSetting.id,
			AccessToken__c = integrationSetting.accessToken,
			LastAccessTokenTime__c = integrationSetting.lastAccessTokenTime
		);

		update updateIntegrationSetting;
	}

	public class CustomException extends Exception {}

	public class AccessTokenLog {
		public String response = '';
		public String payload = '';
		public String endpoint = '';
		public Integer statusCode = 400;

		public AccessTokenLog() {}
	}

	public class IntegrationSettings {
		public String id;

		public Decimal lastAccessTokenTime;
		public Decimal accessTokenTime;
		public Decimal timeout;

		public String endpointAccessToken;
		public String accessToken;

		public String endpoint;
		public String clientId;
		public String clientSecret;
		public String user;
		public String password;
		public String method;

		public Boolean hasUpdateAccessToken;

		public IntegrationSettings(IntegrationSetting__c integrationSetting) {
			this.id = integrationSetting.Id;

			this.lastAccessTokenTime = integrationSetting.LastAccessTokenTime__c;
			this.accessTokenTime = integrationSetting.AccessTokenTime__c;
			this.timeout = integrationSetting.Timeout__c;

			this.endpointAccessToken = integrationSetting.EndpointAccessToken__c;
			this.accessToken = integrationSetting.AccessToken__c;

			this.endpoint = integrationSetting.Endpoint__c;
			this.clientId = integrationSetting.ClientId__c;
			this.clientSecret = integrationSetting.ClientSecret__c;
			this.user = integrationSetting.User__c;
			this.password = integrationSetting.Password__c;
			this.method = integrationSetting.Method__c;

			this.hasUpdateAccessToken = false;
		}

		public void changeAccessTokenTime(Decimal newAccessTokenTime, String accessToken) {
			this.hasUpdateAccessToken = true;
			this.lastAccessTokenTime = newAccessTokenTime;
			this.accessToken = accessToken;
		}
	}
}