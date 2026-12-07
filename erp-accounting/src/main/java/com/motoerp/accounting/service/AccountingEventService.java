package com.motoerp.accounting.service;

import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.motoerp.accounting.api.AccountingEventDtos.PurchaseCompletedLine;
import com.motoerp.accounting.api.AccountingEventDtos.PurchaseReceiptCompletedPayload;
import com.motoerp.accounting.api.AccountingEventDtos.SalesCompletedLine;
import com.motoerp.accounting.api.AccountingEventDtos.SalesShipmentCompletedPayload;
import com.motoerp.accounting.domain.Payable;
import com.motoerp.accounting.domain.Receivable;
import com.motoerp.accounting.mapper.PayableMapper;
import com.motoerp.accounting.mapper.ReceivableMapper;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.event.EventContractException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Instant;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

@Service
public class AccountingEventService {

    private static final String OPEN = "OPEN";

    private final ReceivableMapper receivables;
    private final PayableMapper payables;

    public AccountingEventService(ReceivableMapper receivables, PayableMapper payables) {
        this.receivables = receivables;
        this.payables = payables;
    }

    @Transactional
    public void recordSalesShipment(String sourceEventId, SalesShipmentCompletedPayload payload) {
        BigDecimal totalAmount = validateSales(payload);
        List<Receivable> matches = receivables.selectList(Wrappers.<Receivable>lambdaQuery()
                .and(w -> w.eq(Receivable::getSourceEventId, sourceEventId)
                        .or().eq(Receivable::getSourceShipmentId, payload.shipmentId())));
        if (matches.size() > 1) {
            throw BusinessException.conflict("FIN_SOURCE_ALREADY_RECORDED",
                    "发货来源对应了多条应收记录，请人工核查");
        }
        if (!matches.isEmpty()) {
            Receivable existing = matches.getFirst();
            if (!sourceEventId.equals(existing.getSourceEventId())
                    || !payload.shipmentId().equals(existing.getSourceShipmentId())
                    || existing.getOriginalAmount().compareTo(totalAmount) != 0) {
                throw BusinessException.conflict("FIN_SOURCE_ALREADY_RECORDED",
                        "发货来源已生成应收，但事件或金额不一致");
            }
            return;
        }

        Receivable receivable = new Receivable();
        receivable.setReceivableNo(AccountingNumbers.receivableNo());
        receivable.setSourceEventId(sourceEventId);
        receivable.setSourceShipmentId(payload.shipmentId());
        receivable.setSalesOrderId(payload.salesOrderId());
        receivable.setSalesOrderNo(payload.salesOrderNo());
        receivable.setCustomerId(payload.customerId());
        receivable.setCustomerCode(payload.customerCode());
        receivable.setCustomerName(payload.customerName());
        receivable.setOriginalAmount(totalAmount);
        receivable.setSettledAmount(new BigDecimal("0.00"));
        receivable.setStatus(OPEN);
        receivable.setVersion(0);
        receivables.insert(receivable);
    }

    @Transactional
    public void recordPurchaseReceipt(String sourceEventId, PurchaseReceiptCompletedPayload payload) {
        BigDecimal totalAmount = validatePurchase(payload);
        List<Payable> matches = payables.selectList(Wrappers.<Payable>lambdaQuery()
                .and(w -> w.eq(Payable::getSourceEventId, sourceEventId)
                        .or().eq(Payable::getSourceReceiptId, payload.receiptId())));
        if (matches.size() > 1) {
            throw BusinessException.conflict("FIN_SOURCE_ALREADY_RECORDED",
                    "收货来源对应了多条应付记录，请人工核查");
        }
        if (!matches.isEmpty()) {
            Payable existing = matches.getFirst();
            if (!sourceEventId.equals(existing.getSourceEventId())
                    || !payload.receiptId().equals(existing.getSourceReceiptId())
                    || existing.getOriginalAmount().compareTo(totalAmount) != 0) {
                throw BusinessException.conflict("FIN_SOURCE_ALREADY_RECORDED",
                        "收货来源已生成应付，但事件或金额不一致");
            }
            return;
        }

        Payable payable = new Payable();
        payable.setPayableNo(AccountingNumbers.payableNo());
        payable.setSourceEventId(sourceEventId);
        payable.setSourceReceiptId(payload.receiptId());
        payable.setPurchaseOrderId(payload.purchaseOrderId());
        payable.setPurchaseOrderNo(payload.purchaseOrderNo());
        payable.setSupplierId(payload.supplierId());
        payable.setSupplierCode(payload.supplierCode());
        payable.setSupplierName(payload.supplierName());
        payable.setOriginalAmount(totalAmount);
        payable.setSettledAmount(new BigDecimal("0.00"));
        payable.setStatus(OPEN);
        payable.setVersion(0);
        payables.insert(payable);
    }

    private BigDecimal validateSales(SalesShipmentCompletedPayload payload) {
        if (payload == null) {
            throw contract("payload is missing");
        }
        requirePositive(payload.shipmentId(), "shipmentId");
        requireText(payload.shipmentNo(), "shipmentNo");
        requirePositive(payload.salesOrderId(), "salesOrderId");
        requireText(payload.salesOrderNo(), "salesOrderNo");
        requirePositive(payload.customerId(), "customerId");
        requireText(payload.customerCode(), "customerCode");
        requireText(payload.customerName(), "customerName");
        requirePositive(payload.warehouseId(), "warehouseId");
        requireCompletedAt(payload.completedAt());
        if (payload.lines() == null || payload.lines().isEmpty()) {
            throw contract("lines must not be empty");
        }
        Set<Long> lineIds = new HashSet<>();
        BigDecimal total = new BigDecimal("0.00");
        for (SalesCompletedLine line : payload.lines()) {
            if (line == null) {
                throw contract("line is missing");
            }
            requirePositive(line.salesOrderLineId(), "salesOrderLineId");
            if (!lineIds.add(line.salesOrderLineId())) {
                throw contract("duplicate salesOrderLineId");
            }
            requirePositive(line.lineNo(), "lineNo");
            requirePositive(line.itemId(), "itemId");
            requireText(line.itemCode(), "itemCode");
            requireText(line.itemName(), "itemName");
            requireText(line.unit(), "unit");
            total = total.add(lineAmount(line.quantity(), line.unitPrice(), line.lineAmount()));
        }
        return declaredTotal(payload.totalAmount(), total);
    }

    private BigDecimal validatePurchase(PurchaseReceiptCompletedPayload payload) {
        if (payload == null) {
            throw contract("payload is missing");
        }
        requirePositive(payload.receiptId(), "receiptId");
        requireText(payload.receiptNo(), "receiptNo");
        requirePositive(payload.purchaseOrderId(), "purchaseOrderId");
        requireText(payload.purchaseOrderNo(), "purchaseOrderNo");
        requirePositive(payload.supplierId(), "supplierId");
        requireText(payload.supplierCode(), "supplierCode");
        requireText(payload.supplierName(), "supplierName");
        requirePositive(payload.warehouseId(), "warehouseId");
        requireCompletedAt(payload.completedAt());
        if (payload.lines() == null || payload.lines().isEmpty()) {
            throw contract("lines must not be empty");
        }
        Set<Long> lineIds = new HashSet<>();
        BigDecimal total = new BigDecimal("0.00");
        for (PurchaseCompletedLine line : payload.lines()) {
            if (line == null) {
                throw contract("line is missing");
            }
            requirePositive(line.purchaseOrderLineId(), "purchaseOrderLineId");
            if (!lineIds.add(line.purchaseOrderLineId())) {
                throw contract("duplicate purchaseOrderLineId");
            }
            requirePositive(line.lineNo(), "lineNo");
            requirePositive(line.itemId(), "itemId");
            requireText(line.itemCode(), "itemCode");
            requireText(line.itemName(), "itemName");
            requireText(line.unit(), "unit");
            total = total.add(lineAmount(line.quantity(), line.unitPrice(), line.lineAmount()));
        }
        return declaredTotal(payload.totalAmount(), total);
    }

    private BigDecimal lineAmount(BigDecimal quantity, BigDecimal unitPrice, BigDecimal lineAmount) {
        if (quantity == null || quantity.signum() <= 0) {
            throw contract("line quantity must be greater than 0");
        }
        if (fractionDigits(quantity) > 3) {
            throw contract("line quantity has more than 3 fraction digits");
        }
        BigDecimal price = money(unitPrice, "line unitPrice");
        BigDecimal amount = money(lineAmount, "lineAmount");
        BigDecimal expected = quantity.multiply(price).setScale(2, RoundingMode.HALF_UP);
        if (amount.compareTo(expected) != 0) {
            throw contract("lineAmount does not equal quantity * unitPrice");
        }
        return amount;
    }

    private BigDecimal declaredTotal(BigDecimal totalAmount, BigDecimal linesTotal) {
        BigDecimal declared = money(totalAmount, "totalAmount");
        if (declared.compareTo(linesTotal) != 0) {
            throw contract("totalAmount does not equal the sum of lineAmount");
        }
        return declared;
    }

    private BigDecimal money(BigDecimal value, String field) {
        if (value == null) {
            throw contract(field + " is missing");
        }
        if (value.signum() < 0) {
            throw contract(field + " must not be negative");
        }
        if (fractionDigits(value) > 2) {
            throw contract(field + " has more than 2 fraction digits");
        }
        return value.setScale(2, RoundingMode.UNNECESSARY);
    }

    private int fractionDigits(BigDecimal value) {
        return Math.max(0, value.stripTrailingZeros().scale());
    }

    private void requireCompletedAt(Instant completedAt) {
        if (completedAt == null) {
            throw contract("completedAt is missing");
        }
    }

    private void requirePositive(Long value, String field) {
        if (value == null || value <= 0) {
            throw contract(field + " must be positive");
        }
    }

    private void requirePositive(Integer value, String field) {
        if (value == null || value <= 0) {
            throw contract(field + " must be positive");
        }
    }

    private void requireText(String value, String field) {
        if (value == null || value.isBlank()) {
            throw contract(field + " is missing");
        }
    }

    private EventContractException contract(String detail) {
        return new EventContractException("EVENT_CONTRACT_INVALID: " + detail);
    }
}
