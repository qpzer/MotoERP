package com.motoerp.inventory.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.inventory.domain.InvStockReservation;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Update;

public interface InvStockReservationMapper extends BaseMapper<InvStockReservation> {

    @Update("UPDATE inv_stock_reservation SET status = 'RELEASED', updated_at = UTC_TIMESTAMP(6) "
            + "WHERE id = #{id} AND status = 'RESERVED'")
    int markReleased(@Param("id") Long id);

    @Update("UPDATE inv_stock_reservation SET status = 'CONSUMED', updated_at = UTC_TIMESTAMP(6) "
            + "WHERE id = #{id} AND status = 'RESERVED'")
    int markConsumed(@Param("id") Long id);
}
