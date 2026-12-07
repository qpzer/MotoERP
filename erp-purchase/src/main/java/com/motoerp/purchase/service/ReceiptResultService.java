package com.motoerp.purchase.service;

import com.motoerp.common.api.BusinessException;
import com.motoerp.common.event.EventContractException;
import com.motoerp.purchase.api.PurchaseReceiptEvents;
import com.motoerp.purchase.domain.PurchaseOrder;
import com.motoerp.purchase.domain.ReceiptInstruction;
import com.motoerp.purchase.mapper.PurchaseOrderMapper;
import com.motoerp.purchase.mapper.ReceiptInstructionMapper;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

@Service
public class ReceiptResultService {

    private static final Logger log = LoggerFactory.getLogger(ReceiptResultService.class);
    private static final int MAX_REASON_LENGTH = 1000;

    private final ReceiptInstructionMapper receipts;
    private final PurchaseOrderMapper orders;

    public ReceiptResultService(ReceiptInstructionMapper receipts, PurchaseOrderMapper orders) {
        this.receipts = receipts;
        this.orders = orders;
    }

    public void complete(PurchaseReceiptEvents.Completed payload) {
        ReceiptInstruction receipt = requireReceipt(payload.receiptId(), payload.purchaseOrderId());
        PurchaseOrder order = requireOrder(receipt.getPurchaseOrderId());
        if (!receipt.getId().equals(order.getCurrentReceiptId())) {
            log.warn("late completed result ignored for order orderId={} receiptId={} currentReceiptId={}",
                    order.getId(), receipt.getId(), order.getCurrentReceiptId());
            return;
        }
        if (!"PROCESSING".equals(receipt.getStatus()) || !"RECEIVING".equals(order.getStatus())) {
            log.warn("completed result ignored because state changed orderId={} orderStatus={} receiptId={} status={}",
                    order.getId(), order.getStatus(), receipt.getId(), receipt.getStatus());
            return;
        }
        if (receipts.markSucceeded(receipt.getId()) != 1
                || orders.markReceived(order.getId(), receipt.getId()) != 1) {
            throw BusinessException.conflict("PURCHASE_RECEIPT_STATE_CONFLICT", "收货结果与其他请求冲突");
        }
        log.info("purchase receipt completed orderId={} receiptId={} receiptNo={}",
                order.getId(), receipt.getId(), receipt.getReceiptNo());
    }

    public void fail(PurchaseReceiptEvents.Failed payload) {
        ReceiptInstruction receipt = requireReceipt(payload.receiptId(), payload.purchaseOrderId());
        PurchaseOrder order = requireOrder(receipt.getPurchaseOrderId());
        if (!receipt.getId().equals(order.getCurrentReceiptId())) {
            log.warn("late failed result ignored for order orderId={} receiptId={} currentReceiptId={}",
                    order.getId(), receipt.getId(), order.getCurrentReceiptId());
            return;
        }
        if (!"PROCESSING".equals(receipt.getStatus()) || !"RECEIVING".equals(order.getStatus())) {
            log.warn("failed result ignored because state changed orderId={} orderStatus={} receiptId={} status={}",
                    order.getId(), order.getStatus(), receipt.getId(), receipt.getStatus());
            return;
        }
        String reason = failureReason(payload);
        if (receipts.markFailed(receipt.getId(), reason) != 1
                || orders.markReceiptFailed(order.getId(), receipt.getId(), reason) != 1) {
            throw BusinessException.conflict("PURCHASE_RECEIPT_STATE_CONFLICT", "收货结果与其他请求冲突");
        }
        log.info("purchase receipt failed orderId={} receiptId={} receiptNo={} reason={}",
                order.getId(), receipt.getId(), receipt.getReceiptNo(), reason);
    }

    private ReceiptInstruction requireReceipt(Long receiptId, Long purchaseOrderId) {
        if (receiptId == null || purchaseOrderId == null) {
            throw new EventContractException("EVENT_CONTRACT_INVALID: receipt result identity is required");
        }
        ReceiptInstruction receipt = receipts.selectForUpdate(receiptId);
        if (receipt == null) {
            throw new EventContractException("EVENT_CONTRACT_INVALID: receipt does not exist");
        }
        if (!purchaseOrderId.equals(receipt.getPurchaseOrderId())) {
            throw new EventContractException("EVENT_CONTRACT_INVALID: receipt does not belong to purchase order");
        }
        return receipt;
    }

    private PurchaseOrder requireOrder(long orderId) {
        PurchaseOrder order = orders.selectForUpdate(orderId);
        if (order == null) {
            throw new EventContractException("EVENT_CONTRACT_INVALID: purchase order does not exist");
        }
        return order;
    }

    private String failureReason(PurchaseReceiptEvents.Failed payload) {
        String code = payload.errorCode() == null || payload.errorCode().isBlank()
                ? "PURCHASE_RECEIPT_FAILED" : payload.errorCode().trim();
        String message = payload.errorMessage() == null || payload.errorMessage().isBlank()
                ? "收货处理失败" : payload.errorMessage().trim();
        String reason = code + ": " + message.replace('\r', ' ').replace('\n', ' ');
        return reason.length() <= MAX_REASON_LENGTH ? reason : reason.substring(0, MAX_REASON_LENGTH);
    }
}
