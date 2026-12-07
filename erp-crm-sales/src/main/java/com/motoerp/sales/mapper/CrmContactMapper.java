package com.motoerp.sales.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.sales.domain.CrmContact;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Update;

public interface CrmContactMapper extends BaseMapper<CrmContact> {

    @Update("UPDATE crm_contact SET is_primary = FALSE, updated_at = CURRENT_TIMESTAMP(6) "
            + "WHERE customer_id = #{customerId} AND is_primary = TRUE")
    int clearPrimary(@Param("customerId") long customerId);
}
