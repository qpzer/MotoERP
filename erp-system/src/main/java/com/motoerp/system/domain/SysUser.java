package com.motoerp.system.domain;

import com.baomidou.mybatisplus.annotation.TableName;

@TableName("sys_user")
public class SysUser extends VersionedEntity {
    private String username;
    private String passwordHash;
    private String displayName;
    private String status;

    public String getUsername() { return username; }
    public void setUsername(String username) { this.username = username; }
    public String getPasswordHash() { return passwordHash; }
    public void setPasswordHash(String passwordHash) { this.passwordHash = passwordHash; }
    public String getDisplayName() { return displayName; }
    public void setDisplayName(String displayName) { this.displayName = displayName; }
    public String getStatus() { return status; }
    public void setStatus(String status) { this.status = status; }
}
