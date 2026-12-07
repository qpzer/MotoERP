package com.motoerp.accounting.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.motoerp.accounting.domain.Receivable;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

import java.math.BigDecimal;

public interface ReceivableMapper extends BaseMapper<Receivable> {

    @Select("SELECT * FROM fin_receivable WHERE id = #{id} FOR UPDATE")
    Receivable selectForUpdate(@Param("id") long id);

    @Select("SELECT COALESCE(SUM(original_amount), 0) FROM fin_receivable")
    BigDecimal sumOriginalAmount();

    @Select("SELECT COALESCE(SUM(original_amount - settled_amount), 0) FROM fin_receivable")
    BigDecimal sumBalance();

    @Update("""
            UPDATE fin_receivable
               SET settled_amount = settled_amount + #{amount},
                   status = #{toStatus},
                   version = version + 1,
                   updated_at = CURRENT_TIMESTAMP(6)
             WHERE id = #{id}
               AND version = #{version}
               AND status IN ('OPEN', 'PARTIALLY_SETTLED')
               AND settled_amount + #{amount} <= original_amount
            """)
    int settle(@Param("id") long id, @Param("amount") BigDecimal amount,
               @Param("toStatus") String toStatus, @Param("version") int version);
}
