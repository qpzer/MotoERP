package com.motoerp.purchase.api;

import jakarta.validation.constraints.Min;

import java.time.LocalDateTime;

public final class ReceiptDtos {

    private ReceiptDtos() {
    }

    public record ReceiptActionRequest(@Min(0) Integer version) {
    }

    public record ReceiptCreateCommand(Long id, Integer version) {
    }

    public record ReceiptResponse(Long id, String receiptNo, Long purchaseOrderId, String purchaseOrderNo,
                                  Long warehouseId, String requestId, String eventId, String status,
                                  String failureReason, Integer version, LocalDateTime createdAt,
                                  LocalDateTime updatedAt) {
    }
}
