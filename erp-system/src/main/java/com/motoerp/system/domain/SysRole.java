package com.motoerp.system.domain;

import com.baomidou.mybatisplus.annotation.TableName;

@TableName("sys_role")
public class SysRole extends VersionedEntity {
    private String code;
    private String name;
    private String status;

    public String getCode() { return code; }
    public void setCode(String code) { this.code = code; }
    public String getName() { return name; }
    public void setName(String name) { this.name = name; }
    public String getStatus() { return status; }
    public void setStatus(String status) { this.status = status; }
}
