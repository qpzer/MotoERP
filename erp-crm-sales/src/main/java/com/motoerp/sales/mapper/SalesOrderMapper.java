package com.motoerp.sales.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.sales.domain.SalesOrder;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

public interface SalesOrderMapper extends BaseMapper<SalesOrder> {

    @Select("SELECT * FROM sales_order WHERE id = #{id} FOR UPDATE")
    SalesOrder selectForUpdate(@Param("id") long id);

    @Update({
            "<script>",
            "UPDATE sales_order SET status = #{toStatus}, last_error = NULL, "
                    + "version = version + 1, updated_at = CURRENT_TIMESTAMP(6) ",
            "WHERE id = #{id} AND status = #{fromStatus}",
            "<if test='version != null'> AND version = #{version}</if>",
            "</script>"
    })
    int transitionStatus(@Param("id") long id, @Param("fromStatus") String fromStatus,
                         @Param("toStatus") String toStatus, @Param("version") Integer version);
}
