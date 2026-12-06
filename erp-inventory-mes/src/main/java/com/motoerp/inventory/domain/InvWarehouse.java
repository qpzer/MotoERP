package com.motoerp.inventory.domain;

import com.baomidou.mybatisplus.annotation.TableName;

@TableName("inv_warehouse")
public class InvWarehouse extends VersionedEntity {

    private String code;
    private String name;
    private String location;
    private String status;

    public String getCode() { return code; }
    public void setCode(String code) { this.code = code; }
    public String getName() { return name; }
    public void setName(String name) { this.name = name; }
    public String getLocation() { return location; }
    public void setLocation(String location) { this.location = location; }
    public String getStatus() { return status; }
    public void setStatus(String status) { this.status = status; }
}
