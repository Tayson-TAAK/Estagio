public with sharing class OrderService {
    private TriggerUtil triggerUtil;
    private List<Order> newList;
    private Map<Id, SObject> oldMap;

    public static Boolean isProcessingCallout = false;

    public OrderService(OrderHandler triggerHandler) {
        this.triggerUtil = new TriggerUtil(triggerHandler);
        this.newList = (List<Order>) triggerHandler.newList;
        this.oldMap = triggerHandler.oldMap;
    }

    public void beforeUpdate() {
        List<Id> listOrderID = new List<Id>();
        List<Id> listAccountID = new List<Id>();

        for (Order o : this.newList) {
            Order oldOrder = this.oldMap != null ? (Order) this.oldMap.get(o.Id) : null;

            if (
                oldOrder != null &&
                String.isNotBlank(oldOrder.ExternalId__c) &&
                !IntegrationInboundOrder.isInboundContext &&
                !isProcessingCallout
            ) {
                o.addError('[!] Este pedido já possui código ERP e só pode ser alterado via integração TOTVS. [!]');
                continue;
            }

            listOrderID.add(o.Id);
            listAccountID.add(o.AccountId);
        }

        if (listOrderID.isEmpty()) return;

        List<OrderItem> listOrderItem = [
            SELECT Final_Price__c, OrderId
            FROM OrderItem
            WHERE OrderId IN :listOrderID
        ];

        for (Order o : this.newList) {
            if (o.hasErrors()) continue;
            
            o.Total_Price_with_Tax__c = 0;
            for (OrderItem orderP : listOrderItem) {
                if (orderP.OrderId == o.Id) {
                    o.Total_Price_with_Tax__c += orderP.Final_Price__c;
                }
            }
        }
    }

    public void afterInsert() {
        List<String> orderIdsToSend = new List<String>();
        for (Order o : this.newList) {
            if (shouldSendToERP(o, null)) {
                orderIdsToSend.add(o.Id);
            }
        }
        if (!orderIdsToSend.isEmpty()) {
            sendOrdersAsync(orderIdsToSend);
        }
    }

    public void afterUpdate() {
        if (isProcessingCallout || IntegrationInboundOrder.isInboundContext) return;

        List<String> orderIdsToSend = new List<String>();
        for (Order o : this.newList) {
            Order oldOrder = this.oldMap != null ? (Order) this.oldMap.get(o.Id) : null;
            if (shouldSendToERP(o, oldOrder)) {
                orderIdsToSend.add(o.Id);
            }
        }
        if (!orderIdsToSend.isEmpty()) {
            sendOrdersAsync(orderIdsToSend);
        }
    }

    private Boolean shouldSendToERP(Order newOrd, Order oldOrd) {
        if (oldOrd == null) {
            return String.isBlank(newOrd.ExternalId__c);
        }
        return newOrd.Status != oldOrd.Status || newOrd.Total_Price_with_Tax__c != oldOrd.Total_Price_with_Tax__c;
    }

    @future(callout=true)
    public static void sendOrdersAsync(List<String> orderIdList) {
        try {
            isProcessingCallout = true;
            CalloutOrder.executeCalloutOrder(orderIdList);
        } finally {
            isProcessingCallout = false;
        }
    }
}