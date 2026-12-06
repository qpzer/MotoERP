package com.motoerp.system.domain;

import com.baomidou.mybatisplus.annotation.Version;

public abstract class VersionedEntity extends BaseEntity {

    @Version
    private Integer version;

    public Integer getVersion() { return version; }
    public void setVersion(Integer version) { this.version = version; }
}
