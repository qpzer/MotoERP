package com.motoerp.purchase.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.purchase.domain.ReceiptInstruction;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

public interface ReceiptInstructionMapper extends BaseMapper<ReceiptInstruction> {

    @Select("SELECT * FROM receipt_instruction WHERE id = #{id} FOR UPDATE")
    ReceiptInstruction selectForUpdate(@Param("id") long id);

    @Update("UPDATE receipt_instruction SET status = 'SUCCEEDED', failure_reason = NULL, "
            + "version = version + 1, updated_at = CURRENT_TIMESTAMP(6) "
            + "WHERE id = #{id} AND status = 'PROCESSING'")
    int markSucceeded(@Param("id") long id);

    @Update("UPDATE receipt_instruction SET status = 'FAILED', failure_reason = #{failureReason}, "
            + "version = version + 1, updated_at = CURRENT_TIMESTAMP(6) "
            + "WHERE id = #{id} AND status = 'PROCESSING'")
    int markFailed(@Param("id") long id, @Param("failureReason") String failureReason);
}
