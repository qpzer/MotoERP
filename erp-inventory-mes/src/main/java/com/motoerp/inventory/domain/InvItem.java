package com.motoerp.inventory.domain;

import com.baomidou.mybatisplus.annotation.TableName;

@TableName("inv_item")
public class InvItem extends VersionedEntity {

    private String code;
    private String name;
    private String itemType;
    private String unit;
    private String status;

    public String getCode() { return code; }
    public void setCode(String code) { this.code = code; }
    public String getName() { return name; }
    public void setName(String name) { this.name = name; }
    public String getItemType() { return itemType; }
    public void setItemType(String itemType) { this.itemType = itemType; }
    public String getUnit() { return unit; }
    public void setUnit(String unit) { this.unit = unit; }
    public String getStatus() { return status; }
    public void setStatus(String status) { this.status = status; }
}
