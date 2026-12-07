package com.motoerp.accounting.service;

import com.motoerp.accounting.api.AccountingDtos.SettlementCommand;
import com.motoerp.accounting.api.AccountingDtos.SettlementRequest;
import com.motoerp.accounting.api.AccountingDtos.SettlementResponse;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import org.springframework.stereotype.Service;

@Service
public class SettlementService {

    public static final String RECEIVABLE_OPERATION = "FIN_RECEIVABLE_SETTLE";
    public static final String PAYABLE_OPERATION = "FIN_PAYABLE_SETTLE";

    private final ReceivableSettlementService receivableSettlements;
    private final PayableSettlementService payableSettlements;
    private final IdempotencyService idempotency;

    public SettlementService(ReceivableSettlementService receivableSettlements,
                             PayableSettlementService payableSettlements,
                             IdempotencyService idempotency) {
        this.receivableSettlements = receivableSettlements;
        this.payableSettlements = payableSettlements;
        this.idempotency = idempotency;
    }

    public IdempotencyResult<SettlementResponse> settleReceivable(long userId, long receivableId,
                                                                  String idempotencyKey,
                                                                  SettlementRequest request) {
        String requestId = AccountingNumbers.requestId(userId, RECEIVABLE_OPERATION, idempotencyKey,
                receivableId);
        return idempotency.execute(userId, RECEIVABLE_OPERATION, idempotencyKey,
                new SettlementCommand(receivableId, request), SettlementResponse.class,
                value -> value.id().toString(),
                () -> receivableSettlements.settle(receivableId, request, userId, requestId));
    }

    public IdempotencyResult<SettlementResponse> settlePayable(long userId, long payableId,
                                                               String idempotencyKey,
                                                               SettlementRequest request) {
        String requestId = AccountingNumbers.requestId(userId, PAYABLE_OPERATION, idempotencyKey,
                payableId);
        return idempotency.execute(userId, PAYABLE_OPERATION, idempotencyKey,
                new SettlementCommand(payableId, request), SettlementResponse.class,
                value -> value.id().toString(),
                () -> payableSettlements.settle(payableId, request, userId, requestId));
    }
}
