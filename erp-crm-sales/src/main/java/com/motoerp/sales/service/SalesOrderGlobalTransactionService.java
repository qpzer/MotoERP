package com.motoerp.sales.service;

import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderActionCommand;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderResponse;
import org.apache.seata.spring.annotation.GlobalTransactional;
import org.springframework.stereotype.Service;

@Service
public class SalesOrderGlobalTransactionService {

    private final IdempotencyService idempotency;
    private final SalesOrderTxService transactions;

    public SalesOrderGlobalTransactionService(IdempotencyService idempotency,
                                              SalesOrderTxService transactions) {
        this.idempotency = idempotency;
        this.transactions = transactions;
    }

    @GlobalTransactional(rollbackFor = Exception.class)
    public IdempotencyResult<SalesOrderResponse> confirm(long userId, long orderId,
                                                         SalesOrderActionCommand command, String key) {
        return idempotency.execute(userId, "SALES_ORDER_CONFIRM", key, command,
                SalesOrderResponse.class, value -> value.id().toString(),
                () -> transactions.confirm(orderId, command.version()));
    }

    @GlobalTransactional(rollbackFor = Exception.class)
    public IdempotencyResult<SalesOrderResponse> cancelConfirmed(long userId, long orderId,
                                                                 SalesOrderActionCommand command, String key) {
        return idempotency.execute(userId, "SALES_ORDER_CANCEL", key, command,
                SalesOrderResponse.class, value -> value.id().toString(),
                () -> transactions.cancelConfirmed(orderId, command.version()));
    }
}
