package com.motoerp.purchase.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.event.OutboxService;
import com.motoerp.purchase.api.ReceiptDtos.ReceiptResponse;
import com.motoerp.purchase.domain.PurchaseOrder;
import com.motoerp.purchase.domain.ReceiptInstruction;
import com.motoerp.purchase.mapper.PurchaseOrderMapper;
import com.motoerp.purchase.mapper.ReceiptInstructionMapper;
import org.springframework.stereotype.Service;

import java.util.List;
import java.util.Locale;

@Service
public class ReceiptService {

    static final String RECEIPT_AGGREGATE = "RECEIPT";
    static final String RECEIPT_REQUESTED_EVENT = "PurchaseReceiptRequestedV1";

    private final ReceiptInstructionMapper receipts;
    private final PurchaseOrderMapper orders;
    private final OutboxService outbox;

    public ReceiptService(ReceiptInstructionMapper receipts, PurchaseOrderMapper orders,
                          OutboxService outbox) {
        this.receipts = receipts;
        this.orders = orders;
        this.outbox = outbox;
    }

    public PageResult<ReceiptResponse> list(long orderId, int page, int size, String sort) {
        PurchaseOrder order = orders.selectById(orderId);
        if (order == null) {
            throw BusinessException.notFound("采购订单不存在");
        }
        LambdaQueryWrapper<ReceiptInstruction> query = Wrappers.<ReceiptInstruction>lambdaQuery()
                .eq(ReceiptInstruction::getPurchaseOrderId, orderId);
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("receiptno,")) {
            query.orderBy(true, ascending, ReceiptInstruction::getReceiptNo);
        } else if (sortKey.startsWith("status,")) {
            query.orderBy(true, ascending, ReceiptInstruction::getStatus);
        } else if (sortKey.startsWith("updatedat,")) {
            query.orderBy(true, ascending, ReceiptInstruction::getUpdatedAt);
        } else {
            query.orderBy(true, ascending, ReceiptInstruction::getCreatedAt);
        }
        query.orderByDesc(ReceiptInstruction::getId);
        Page<ReceiptInstruction> result = receipts.selectPage(new Page<>(page, size), query);
        List<ReceiptResponse> content = result.getRecords().stream()
                .map(receipt -> response(receipt, order.getOrderNo()))
                .toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    public ReceiptResponse get(long id) {
        ReceiptInstruction receipt = entity(id);
        PurchaseOrder order = orders.selectById(receipt.getPurchaseOrderId());
        return response(receipt, order == null ? null : order.getOrderNo());
    }

    ReceiptInstruction entity(long id) {
        ReceiptInstruction receipt = receipts.selectById(id);
        if (receipt == null) {
            throw BusinessException.notFound("收货指令不存在");
        }
        return receipt;
    }

    private ReceiptResponse response(ReceiptInstruction receipt, String purchaseOrderNo) {
        String eventId = outbox.eventId(RECEIPT_AGGREGATE, receipt.getId(), RECEIPT_REQUESTED_EVENT);
        return new ReceiptResponse(receipt.getId(), receipt.getReceiptNo(), receipt.getPurchaseOrderId(),
                purchaseOrderNo, receipt.getWarehouseId(), receipt.getRequestId(), eventId,
                receipt.getStatus(), receipt.getFailureReason(), receipt.getVersion(),
                receipt.getCreatedAt(), receipt.getUpdatedAt());
    }
}
