package com.motoerp.inventory.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.inventory.domain.InvStock;
import org.apache.ibatis.annotations.Insert;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

import java.math.BigDecimal;

public interface InvStockMapper extends BaseMapper<InvStock> {

    @Update("UPDATE inv_stock SET reserved_qty = reserved_qty + #{quantity}, version = version + 1 "
            + "WHERE item_id = #{itemId} AND warehouse_id = #{warehouseId} "
            + "AND on_hand_qty - reserved_qty >= #{quantity}")
    int reserve(@Param("itemId") Long itemId, @Param("warehouseId") Long warehouseId,
                @Param("quantity") BigDecimal quantity);

    @Update("UPDATE inv_stock SET reserved_qty = reserved_qty - #{quantity}, version = version + 1 "
            + "WHERE item_id = #{itemId} AND warehouse_id = #{warehouseId} AND reserved_qty >= #{quantity}")
    int release(@Param("itemId") Long itemId, @Param("warehouseId") Long warehouseId,
                @Param("quantity") BigDecimal quantity);

    @Update("UPDATE inv_stock SET on_hand_qty = on_hand_qty - #{quantity}, "
            + "reserved_qty = reserved_qty - #{quantity}, version = version + 1 "
            + "WHERE item_id = #{itemId} AND warehouse_id = #{warehouseId} "
            + "AND on_hand_qty >= #{quantity} AND reserved_qty >= #{quantity} "
            + "AND on_hand_qty - reserved_qty >= 0")
    int consumeReserved(@Param("itemId") Long itemId, @Param("warehouseId") Long warehouseId,
                        @Param("quantity") BigDecimal quantity);

    @Update("UPDATE inv_stock SET on_hand_qty = on_hand_qty + #{quantity}, version = version + 1 "
            + "WHERE item_id = #{itemId} AND warehouse_id = #{warehouseId}")
    int addOnHand(@Param("itemId") Long itemId, @Param("warehouseId") Long warehouseId,
                  @Param("quantity") BigDecimal quantity);

    @Insert("INSERT INTO inv_stock (item_id, warehouse_id) VALUES (#{itemId}, #{warehouseId}) "
            + "ON DUPLICATE KEY UPDATE item_id = item_id")
    int ensureStock(@Param("itemId") Long itemId, @Param("warehouseId") Long warehouseId);

    @Select("<script>SELECT COALESCE(SUM(on_hand_qty), 0) FROM inv_stock WHERE 1=1 "
            + "<if test='itemId != null'>AND item_id = #{itemId}</if>"
            + "<if test='warehouseId != null'>AND warehouse_id = #{warehouseId}</if>"
            + "</script>")
    BigDecimal sumOnHand(@Param("itemId") Long itemId, @Param("warehouseId") Long warehouseId);

    @Select("<script>SELECT COALESCE(SUM(reserved_qty), 0) FROM inv_stock WHERE 1=1 "
            + "<if test='itemId != null'>AND item_id = #{itemId}</if>"
            + "<if test='warehouseId != null'>AND warehouse_id = #{warehouseId}</if>"
            + "</script>")
    BigDecimal sumReserved(@Param("itemId") Long itemId, @Param("warehouseId") Long warehouseId);
}
