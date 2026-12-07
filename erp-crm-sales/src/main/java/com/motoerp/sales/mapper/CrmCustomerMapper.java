package com.motoerp.sales.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.sales.domain.CrmCustomer;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;

public interface CrmCustomerMapper extends BaseMapper<CrmCustomer> {

    @Select("SELECT * FROM crm_customer WHERE id = #{id} FOR UPDATE")
    CrmCustomer selectForUpdate(@Param("id") long id);
}
