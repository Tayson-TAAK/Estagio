@RestResource(urlMapping='/calloutOrder/*')
global with sharing class CalloutOrderRestResource {
	@HttpPost
	global static String doPost(List<String> orderIdList) {
		return JSON.serialize(CalloutOrder.executeCalloutOrder(orderIdList));
	}
}