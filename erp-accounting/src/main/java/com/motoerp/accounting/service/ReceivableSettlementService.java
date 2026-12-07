package com.motoerp.accounting.service;

import com.motoerp.accounting.api.AccountingDtos.SettlementRequest;
import com.motoerp.accounting.api.AccountingDtos.SettlementResponse;
import com.motoerp.accounting.domain.Receivable;
import com.motoerp.accounting.domain.Settlement;
import com.motoerp.accounting.mapper.ReceivableMapper;
import com.motoerp.accounting.mapper.SettlementMapper;
import com.motoerp.common.api.BusinessException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDateTime;
import java.time.ZoneOffset;

@Service
public class ReceivableSettlementService {

    private static final String RECEIPT = "RECEIPT";
    private static final String OPEN = "OPEN";
    private static final String PARTIALLY_SETTLED = "PARTIALLY_SETTLED";
    private static final String SETTLED = "SETTLED";

    private final ReceivableMapper receivables;
    private final SettlementMapper settlements;

    public ReceivableSettlementService(ReceivableMapper receivables, SettlementMapper settlements) {
        this.receivables = receivables;
        this.settlements = settlements;
    }

    @Transactional
    public SettlementResponse settle(long receivableId, SettlementRequest request, long userId,
                                     String requestId) {
        if (request.amount() == null || request.amount().signum() <= 0) {
            throw BusinessException.badRequest("核销金额必须大于 0");
        }
        Receivable receivable = receivables.selectForUpdate(receivableId);
        if (receivable == null) {
            throw BusinessException.notFound("应收单不存在");
        }
        if (!OPEN.equals(receivable.getStatus()) && !PARTIALLY_SETTLED.equals(receivable.getStatus())) {
            throw BusinessException.conflict("FIN_SETTLEMENT_EXCEEDS_BALANCE", "应收单已结清，不能继续核销");
        }
        BigDecimal balance = receivable.getOriginalAmount().subtract(receivable.getSettledAmount());
        if (request.amount().compareTo(balance) > 0) {
            throw BusinessException.conflict("FIN_SETTLEMENT_EXCEEDS_BALANCE",
                    "核销金额不能超过未核销余额 " + balance);
        }
        BigDecimal newSettled = receivable.getSettledAmount().add(request.amount())
                .setScale(2, RoundingMode.HALF_UP);
        String newStatus = newSettled.compareTo(receivable.getOriginalAmount()) == 0
                ? SETTLED : PARTIALLY_SETTLED;
        int updated = receivables.settle(receivableId, request.amount(), newStatus,
                receivable.getVersion());
        if (updated != 1) {
            throw BusinessException.conflict("FIN_SETTLEMENT_EXCEEDS_BALANCE", "应收余额已变化，请刷新后重试");
        }

        Settlement settlement = new Settlement();
        settlement.setSettlementNo(AccountingNumbers.settlementNo());
        settlement.setRequestId(requestId);
        settlement.setSettlementType(RECEIPT);
        settlement.setTargetId(receivableId);
        settlement.setAmount(request.amount());
        settlement.setMethod(request.method().trim());
        settlement.setPaidAt(request.paidAt() == null
                ? LocalDateTime.now(ZoneOffset.UTC)
                : LocalDateTime.ofInstant(request.paidAt(), ZoneOffset.UTC));
        settlement.setCreatedBy(userId);
        settlement.setRemark(request.remark());
        settlements.insert(settlement);
        return SettlementMapping.response(settlements.selectById(settlement.getId()));
    }
}
