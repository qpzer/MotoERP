package com.motoerp.inventory.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.inventory.domain.MesProductionMaterial;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Update;

import java.math.BigDecimal;

public interface MesProductionMaterialMapper extends BaseMapper<MesProductionMaterial> {

    @Update("UPDATE mes_production_material SET issued_qty = required_qty, updated_at = UTC_TIMESTAMP(6) "
            + "WHERE id = #{id} AND issued_qty = 0 AND required_qty = #{requiredQty}")
    int markIssued(@Param("id") long id, @Param("requiredQty") BigDecimal requiredQty);
}
