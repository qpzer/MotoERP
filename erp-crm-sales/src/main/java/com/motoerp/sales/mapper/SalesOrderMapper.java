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

    @Update("UPDATE sales_order SET status = 'SHIPPING', current_shipment_id = #{shipmentId}, "
            + "last_error = NULL, version = version + 1, updated_at = UTC_TIMESTAMP(6) "
            + "WHERE id = #{id} AND status = 'CONFIRMED' AND version = #{version}")
    int startShipping(@Param("id") long id, @Param("version") int version, @Param("shipmentId") long shipmentId);

    @Update("UPDATE sales_order SET status = #{status}, last_error = #{error}, "
            + "version = version + 1, updated_at = UTC_TIMESTAMP(6) "
            + "WHERE id = #{id} AND status = 'SHIPPING' AND current_shipment_id = #{shipmentId} "
            + "AND version = #{version}")
    int finishShipping(@Param("id") long id, @Param("version") int version,
                       @Param("shipmentId") long shipmentId, @Param("status") String status,
                       @Param("error") String error);
}
