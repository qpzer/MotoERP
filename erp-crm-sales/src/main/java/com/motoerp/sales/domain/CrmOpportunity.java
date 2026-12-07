package com.motoerp.sales.domain;

import com.baomidou.mybatisplus.annotation.TableName;

import java.math.BigDecimal;

@TableName("crm_opportunity")
public class CrmOpportunity extends VersionedEntity {

    private String code;
    private Long customerId;
    private String name;
    private BigDecimal expectedAmount;
    private Long ownerId;
    private String status;

    public String getCode() { return code; }
    public void setCode(String code) { this.code = code; }
    public Long getCustomerId() { return customerId; }
    public void setCustomerId(Long customerId) { this.customerId = customerId; }
    public String getName() { return name; }
    public void setName(String name) { this.name = name; }
    public BigDecimal getExpectedAmount() { return expectedAmount; }
    public void setExpectedAmount(BigDecimal expectedAmount) { this.expectedAmount = expectedAmount; }
    public Long getOwnerId() { return ownerId; }
    public void setOwnerId(Long ownerId) { this.ownerId = ownerId; }
    public String getStatus() { return status; }
    public void setStatus(String status) { this.status = status; }
}
