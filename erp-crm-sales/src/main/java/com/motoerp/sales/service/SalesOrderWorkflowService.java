package com.motoerp.sales.service;

import com.motoerp.common.api.BusinessException;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderActionCommand;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderResponse;
import com.motoerp.sales.domain.SalesOrder;
import com.motoerp.sales.mapper.SalesOrderMapper;
import org.springframework.stereotype.Service;

@Service
public class SalesOrderWorkflowService {

    private final SalesOrderMapper orders;
    private final SalesOrderTxService transactions;
    private final SalesOrderGlobalTransactionService globalTransactions;
    private final IdempotencyService idempotency;

    public SalesOrderWorkflowService(SalesOrderMapper orders, SalesOrderTxService transactions,
                                     SalesOrderGlobalTransactionService globalTransactions,
                                     IdempotencyService idempotency) {
        this.orders = orders;
        this.transactions = transactions;
        this.globalTransactions = globalTransactions;
        this.idempotency = idempotency;
    }

    public IdempotencyResult<SalesOrderResponse> cancel(long userId, long id,
                                                        SalesOrderActionCommand command, String key) {
        SalesOrder order = orders.selectById(id);
        if (order == null) {
            throw BusinessException.notFound("销售订单不存在");
        }
        return switch (order.getStatus()) {
            case "DRAFT" -> idempotency.execute(userId, "SALES_ORDER_CANCEL", key, command,
                    SalesOrderResponse.class, value -> value.id().toString(),
                    () -> transactions.cancelDraft(id, command.version()));
            case "CONFIRMED", "CANCELLED" -> globalTransactions.cancelConfirmed(userId, id, command, key);
            default -> throw BusinessException.conflict("SALES_ORDER_NOT_CANCELLABLE", "当前订单状态不能取消");
        };
    }
}
