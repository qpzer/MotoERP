package com.motoerp.purchase.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.purchase.domain.PurchaseOrder;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

public interface PurchaseOrderMapper extends BaseMapper<PurchaseOrder> {

    @Select("SELECT * FROM purchase_order WHERE id = #{id} FOR UPDATE")
    PurchaseOrder selectForUpdate(@Param("id") long id);

    @Update({
            "<script>",
            "UPDATE purchase_order SET status = #{toStatus}, last_error = NULL, ",
            "version = version + 1, updated_at = CURRENT_TIMESTAMP(6) ",
            "WHERE id = #{id} AND status = #{fromStatus}",
            "<if test='version != null'> AND version = #{version}</if>",
            "</script>"
    })
    int transitionStatus(@Param("id") long id, @Param("fromStatus") String fromStatus,
                         @Param("toStatus") String toStatus, @Param("version") Integer version);

    @Update({
            "<script>",
            "UPDATE purchase_order SET status = 'RECEIVING', current_receipt_id = #{receiptId}, ",
            "last_error = NULL, version = version + 1, updated_at = CURRENT_TIMESTAMP(6) ",
            "WHERE id = #{id} AND status = 'APPROVED'",
            "<if test='version != null'> AND version = #{version}</if>",
            "</script>"
    })
    int markReceiving(@Param("id") long id, @Param("receiptId") long receiptId,
                      @Param("version") Integer version);

    @Update("UPDATE purchase_order SET status = 'RECEIVED', last_error = NULL, "
            + "version = version + 1, updated_at = CURRENT_TIMESTAMP(6) "
            + "WHERE id = #{id} AND status = 'RECEIVING' AND current_receipt_id = #{receiptId}")
    int markReceived(@Param("id") long id, @Param("receiptId") long receiptId);

    @Update("UPDATE purchase_order SET status = 'APPROVED', last_error = #{lastError}, "
            + "version = version + 1, updated_at = CURRENT_TIMESTAMP(6) "
            + "WHERE id = #{id} AND status = 'RECEIVING' AND current_receipt_id = #{receiptId}")
    int markReceiptFailed(@Param("id") long id, @Param("receiptId") long receiptId,
                          @Param("lastError") String lastError);
}
