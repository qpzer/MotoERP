package com.motoerp.inventory.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.inventory.domain.MesProductionOrder;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

public interface MesProductionOrderMapper extends BaseMapper<MesProductionOrder> {

    @Select("SELECT * FROM mes_production_order WHERE id = #{id} FOR UPDATE")
    MesProductionOrder selectForUpdate(@Param("id") long id);

    @Update("UPDATE mes_production_order SET status = #{toStatus}, version = version + 1, "
            + "updated_at = UTC_TIMESTAMP(6) WHERE id = #{id} AND status = #{fromStatus} "
            + "AND version = #{version}")
    int transition(@Param("id") long id, @Param("fromStatus") String fromStatus,
                   @Param("toStatus") String toStatus, @Param("version") int version);
}
