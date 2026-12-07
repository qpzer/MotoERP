package com.motoerp.accounting.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.accounting.api.AccountingDtos.PayableResponse;
import com.motoerp.accounting.domain.Payable;
import com.motoerp.accounting.mapper.PayableMapper;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import org.springframework.stereotype.Service;

import java.util.List;
import java.util.Locale;

@Service
public class PayableService {

    private final PayableMapper payables;

    public PayableService(PayableMapper payables) {
        this.payables = payables;
    }

    public PageResult<PayableResponse> list(int page, int size, String keyword, String status, String sort) {
        LambdaQueryWrapper<Payable> query = Wrappers.<Payable>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            String value = "%" + keyword.trim() + "%";
            query.and(w -> w.like(Payable::getPayableNo, value)
                    .or().like(Payable::getPurchaseOrderNo, value)
                    .or().like(Payable::getSupplierCode, value)
                    .or().like(Payable::getSupplierName, value));
        }
        if (status != null && !status.isBlank()) {
            query.eq(Payable::getStatus, status);
        }
        applySort(query, sort);
        query.orderByDesc(Payable::getId);
        Page<Payable> result = payables.selectPage(new Page<>(page, size), query);
        List<PayableResponse> content = result.getRecords().stream().map(this::response).toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    public PayableResponse get(long id) {
        return response(entity(id));
    }

    Payable entity(long id) {
        Payable payable = payables.selectById(id);
        if (payable == null) {
            throw BusinessException.notFound("应付单不存在");
        }
        return payable;
    }

    PayableResponse response(Payable payable) {
        return new PayableResponse(payable.getId(), payable.getPayableNo(),
                payable.getSourceEventId(), payable.getSourceReceiptId(),
                payable.getPurchaseOrderId(), payable.getPurchaseOrderNo(),
                payable.getSupplierId(), payable.getSupplierCode(), payable.getSupplierName(),
                payable.getOriginalAmount(), payable.getSettledAmount(),
                payable.getOriginalAmount().subtract(payable.getSettledAmount()),
                payable.getStatus(), payable.getVersion(),
                payable.getCreatedAt(), payable.getUpdatedAt());
    }

    private void applySort(LambdaQueryWrapper<Payable> query, String sort) {
        String normalized = sort == null ? "createdat,desc" : sort.trim().toLowerCase(Locale.ROOT);
        boolean ascending = normalized.endsWith(",asc");
        String field = normalized.contains(",")
                ? normalized.substring(0, normalized.indexOf(',')) : normalized;
        switch (field) {
            case "updatedat" -> query.orderBy(true, ascending, Payable::getUpdatedAt);
            case "payableno" -> query.orderBy(true, ascending, Payable::getPayableNo);
            case "originalamount" -> query.orderBy(true, ascending, Payable::getOriginalAmount);
            case "settledamount" -> query.orderBy(true, ascending, Payable::getSettledAmount);
            case "status" -> query.orderBy(true, ascending, Payable::getStatus);
            default -> query.orderBy(true, ascending, Payable::getCreatedAt);
        }
    }
}
