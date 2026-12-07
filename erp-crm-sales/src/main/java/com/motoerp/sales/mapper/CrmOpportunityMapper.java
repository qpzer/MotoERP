package com.motoerp.sales.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.sales.domain.CrmOpportunity;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

public interface CrmOpportunityMapper extends BaseMapper<CrmOpportunity> {

    @Select("SELECT * FROM crm_opportunity WHERE id = #{id} FOR UPDATE")
    CrmOpportunity selectForUpdate(@Param("id") long id);

    @Update({
            "<script>",
            "UPDATE crm_opportunity SET status = 'WON', version = version + 1, "
                    + "updated_at = CURRENT_TIMESTAMP(6) ",
            "WHERE id = #{id} AND status IN ('OPEN', 'WON')",
            "<if test='version != null'> AND version = #{version}</if>",
            "</script>"
    })
    int markWon(@Param("id") long id, @Param("version") Integer version);

    @Update({
            "<script>",
            "UPDATE crm_opportunity SET status = #{status}, version = version + 1, "
                    + "updated_at = CURRENT_TIMESTAMP(6) ",
            "WHERE id = #{id} AND status = 'OPEN'",
            "<if test='version != null'> AND version = #{version}</if>",
            "</script>"
    })
    int transitionOpen(@Param("id") long id, @Param("status") String status,
                       @Param("version") Integer version);
}
