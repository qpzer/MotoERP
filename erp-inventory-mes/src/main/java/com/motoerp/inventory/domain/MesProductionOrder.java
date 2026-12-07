package com.motoerp.inventory.domain;

import com.baomidou.mybatisplus.annotation.TableName;

import java.math.BigDecimal;

@TableName("mes_production_order")
public class MesProductionOrder extends VersionedEntity {

    private String orderNo;
    private Long productItemId;
    private Long warehouseId;
    private BigDecimal plannedQty;
    private Long bomId;
    private Integer bomVersion;
    private String status;

    public String getOrderNo() { return orderNo; }
    public void setOrderNo(String orderNo) { this.orderNo = orderNo; }
    public Long getProductItemId() { return productItemId; }
    public void setProductItemId(Long productItemId) { this.productItemId = productItemId; }
    public Long getWarehouseId() { return warehouseId; }
    public void setWarehouseId(Long warehouseId) { this.warehouseId = warehouseId; }
    public BigDecimal getPlannedQty() { return plannedQty; }
    public void setPlannedQty(BigDecimal plannedQty) { this.plannedQty = plannedQty; }
    public Long getBomId() { return bomId; }
    public void setBomId(Long bomId) { this.bomId = bomId; }
    public Integer getBomVersion() { return bomVersion; }
    public void setBomVersion(Integer bomVersion) { this.bomVersion = bomVersion; }
    public String getStatus() { return status; }
    public void setStatus(String status) { this.status = status; }
}
