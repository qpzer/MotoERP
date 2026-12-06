package com.motoerp.inventory.domain;

import com.baomidou.mybatisplus.annotation.TableName;

@TableName("mes_bom")
public class MesBom extends VersionedEntity {

    private Long productItemId;
    private Integer bomVersion;
    private String status;
    private String remark;

    public Long getProductItemId() { return productItemId; }
    public void setProductItemId(Long productItemId) { this.productItemId = productItemId; }
    public Integer getBomVersion() { return bomVersion; }
    public void setBomVersion(Integer bomVersion) { this.bomVersion = bomVersion; }
    public String getStatus() { return status; }
    public void setStatus(String status) { this.status = status; }
    public String getRemark() { return remark; }
    public void setRemark(String remark) { this.remark = remark; }
}
