package com.motoerp.system.domain;

import com.baomidou.mybatisplus.annotation.TableName;

@TableName("sys_permission")
public class SysPermission extends BaseEntity {
    private Long parentId;
    private String code;
    private String name;
    private String type;
    private String routePath;
    private Integer sort;

    public Long getParentId() { return parentId; }
    public void setParentId(Long parentId) { this.parentId = parentId; }
    public String getCode() { return code; }
    public void setCode(String code) { this.code = code; }
    public String getName() { return name; }
    public void setName(String name) { this.name = name; }
    public String getType() { return type; }
    public void setType(String type) { this.type = type; }
    public String getRoutePath() { return routePath; }
    public void setRoutePath(String routePath) { this.routePath = routePath; }
    public Integer getSort() { return sort; }
    public void setSort(Integer sort) { this.sort = sort; }
}
