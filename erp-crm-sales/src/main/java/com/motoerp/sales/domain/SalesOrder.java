package com.motoerp.sales.domain;

import com.baomidou.mybatisplus.annotation.TableName;

import java.math.BigDecimal;

@TableName("sales_order")
public class SalesOrder extends VersionedEntity {

    private String orderNo;
    private Long customerId;
    private Long opportunityId;
    private Long warehouseId;
    private Long currentShipmentId;
    private String status;
    private String lastError;
    private BigDecimal totalAmount;
    private String currency;
    private Long createdBy;

    public String getOrderNo() { return orderNo; }
    public void setOrderNo(String orderNo) { this.orderNo = orderNo; }
    public Long getCustomerId() { return customerId; }
    public void setCustomerId(Long customerId) { this.customerId = customerId; }
    public Long getOpportunityId() { return opportunityId; }
    public void setOpportunityId(Long opportunityId) { this.opportunityId = opportunityId; }
    public Long getWarehouseId() { return warehouseId; }
    public void setWarehouseId(Long warehouseId) { this.warehouseId = warehouseId; }
    public Long getCurrentShipmentId() { return currentShipmentId; }
    public void setCurrentShipmentId(Long currentShipmentId) { this.currentShipmentId = currentShipmentId; }
    public String getStatus() { return status; }
    public void setStatus(String status) { this.status = status; }
    public String getLastError() { return lastError; }
    public void setLastError(String lastError) { this.lastError = lastError; }
    public BigDecimal getTotalAmount() { return totalAmount; }
    public void setTotalAmount(BigDecimal totalAmount) { this.totalAmount = totalAmount; }
    public String getCurrency() { return currency; }
    public void setCurrency(String currency) { this.currency = currency; }
    public Long getCreatedBy() { return createdBy; }
    public void setCreatedBy(Long createdBy) { this.createdBy = createdBy; }
}
