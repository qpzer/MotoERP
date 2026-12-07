package com.motoerp.accounting.service;

import com.motoerp.accounting.api.AccountingDtos.SettlementResponse;
import com.motoerp.accounting.domain.Settlement;

import java.time.ZoneOffset;

final class SettlementMapping {

    private SettlementMapping() {
    }

    static SettlementResponse response(Settlement settlement) {
        return new SettlementResponse(settlement.getId(), settlement.getSettlementNo(),
                settlement.getRequestId(), settlement.getSettlementType(), settlement.getTargetId(),
                settlement.getAmount(), settlement.getMethod(),
                settlement.getPaidAt() == null ? null : settlement.getPaidAt().toInstant(ZoneOffset.UTC),
                settlement.getCreatedBy(), settlement.getRemark(),
                settlement.getCreatedAt(), settlement.getUpdatedAt());
    }
}
