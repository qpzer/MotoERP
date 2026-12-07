package com.motoerp.sales.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.sales.domain.ShipmentInstruction;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

public interface ShipmentInstructionMapper extends BaseMapper<ShipmentInstruction> {

    @Select("SELECT * FROM shipment_instruction WHERE id = #{id} FOR UPDATE")
    ShipmentInstruction selectForUpdate(@Param("id") long id);

    @Update("UPDATE shipment_instruction SET status = #{status}, failure_reason = #{failureReason}, "
            + "version = version + 1, updated_at = UTC_TIMESTAMP(6) "
            + "WHERE id = #{id} AND status = 'PROCESSING' AND version = #{version}")
    int finish(@Param("id") long id, @Param("version") int version,
               @Param("status") String status, @Param("failureReason") String failureReason);
}
