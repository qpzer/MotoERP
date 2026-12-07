package com.motoerp.purchase.service;

import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderActionCommand;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderResponse;
import com.motoerp.purchase.api.ReceiptDtos.ReceiptCreateCommand;
import com.motoerp.purchase.api.ReceiptDtos.ReceiptResponse;
import org.springframework.stereotype.Service;

@Service
public class PurchaseOrderWorkflowService {

    private final PurchaseOrderTxService orders;
    private final ReceiptTxService receipts;
    private final IdempotencyService idempotency;

    public PurchaseOrderWorkflowService(PurchaseOrderTxService orders, ReceiptTxService receipts,
                                        IdempotencyService idempotency) {
        this.orders = orders;
        this.receipts = receipts;
        this.idempotency = idempotency;
    }

    public IdempotencyResult<PurchaseOrderResponse> approve(long userId, PurchaseOrderActionCommand command,
                                                            String key) {
        return idempotency.execute(userId, "PURCHASE_ORDER_APPROVE", key, command,
                PurchaseOrderResponse.class, value -> value.id().toString(),
                () -> orders.approve(command.id(), command.version()));
    }

    public IdempotencyResult<PurchaseOrderResponse> cancel(long userId, PurchaseOrderActionCommand command,
                                                           String key) {
        return idempotency.execute(userId, "PURCHASE_ORDER_CANCEL", key, command,
                PurchaseOrderResponse.class, value -> value.id().toString(),
                () -> orders.cancel(command.id(), command.version()));
    }

    public IdempotencyResult<ReceiptResponse> createReceipt(long userId, ReceiptCreateCommand command,
                                                            String key) {
        return idempotency.execute(userId, "PURCHASE_RECEIPT_CREATE", key, command,
                ReceiptResponse.class, value -> value.id().toString(),
                () -> receipts.create(command.id(), command.version()));
    }
}
