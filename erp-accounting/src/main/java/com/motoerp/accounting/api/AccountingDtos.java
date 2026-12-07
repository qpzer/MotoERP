package com.motoerp.accounting.api;

import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.Digits;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

import java.math.BigDecimal;
import java.time.Instant;
import java.time.LocalDateTime;

public final class AccountingDtos {

    private AccountingDtos() {
    }

    public record ReceivableResponse(Long id, String receivableNo, String sourceEventId,
                                     Long sourceShipmentId, Long salesOrderId, String salesOrderNo,
                                     Long customerId, String customerCode, String customerName,
                                     BigDecimal originalAmount, BigDecimal settledAmount, BigDecimal balance,
                                     String status, Integer version,
                                     LocalDateTime createdAt, LocalDateTime updatedAt) {
    }

    public record PayableResponse(Long id, String payableNo, String sourceEventId,
                                  Long sourceReceiptId, Long purchaseOrderId, String purchaseOrderNo,
                                  Long supplierId, String supplierCode, String supplierName,
                                  BigDecimal originalAmount, BigDecimal settledAmount, BigDecimal balance,
                                  String status, Integer version,
                                  LocalDateTime createdAt, LocalDateTime updatedAt) {
    }

    public record DashboardSummaryResponse(BigDecimal salesAmount, BigDecimal purchaseAmount,
                                           BigDecimal receivableBalance, BigDecimal payableBalance) {
    }

    public record SettlementRequest(
            @NotNull @DecimalMin(value = "0", inclusive = false) @Digits(integer = 16, fraction = 2)
            BigDecimal amount,
            @NotBlank @Size(max = 32) String method,
            Instant paidAt,
            @Size(max = 500) String remark) {
    }

    public record SettlementCommand(long id, SettlementRequest request) {
    }

    public record SettlementResponse(Long id, String settlementNo, String requestId, String settlementType,
                                     Long targetId, BigDecimal amount, String method, Instant paidAt,
                                     Long createdBy, String remark,
                                     LocalDateTime createdAt, LocalDateTime updatedAt) {
    }
}
