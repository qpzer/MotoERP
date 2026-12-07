package com.motoerp.accounting.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.accounting.api.AccountingDtos.ReceivableResponse;
import com.motoerp.accounting.domain.Receivable;
import com.motoerp.accounting.mapper.ReceivableMapper;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import org.springframework.stereotype.Service;

import java.util.List;
import java.util.Locale;

@Service
public class ReceivableService {

    private final ReceivableMapper receivables;

    public ReceivableService(ReceivableMapper receivables) {
        this.receivables = receivables;
    }

    public PageResult<ReceivableResponse> list(int page, int size, String keyword, String status, String sort) {
        LambdaQueryWrapper<Receivable> query = Wrappers.<Receivable>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            String value = "%" + keyword.trim() + "%";
            query.and(w -> w.like(Receivable::getReceivableNo, value)
                    .or().like(Receivable::getSalesOrderNo, value)
                    .or().like(Receivable::getCustomerCode, value)
                    .or().like(Receivable::getCustomerName, value));
        }
        if (status != null && !status.isBlank()) {
            query.eq(Receivable::getStatus, status);
        }
        applySort(query, sort);
        query.orderByDesc(Receivable::getId);
        Page<Receivable> result = receivables.selectPage(new Page<>(page, size), query);
        List<ReceivableResponse> content = result.getRecords().stream().map(this::response).toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    public ReceivableResponse get(long id) {
        return response(entity(id));
    }

    Receivable entity(long id) {
        Receivable receivable = receivables.selectById(id);
        if (receivable == null) {
            throw BusinessException.notFound("应收单不存在");
        }
        return receivable;
    }

    ReceivableResponse response(Receivable receivable) {
        return new ReceivableResponse(receivable.getId(), receivable.getReceivableNo(),
                receivable.getSourceEventId(), receivable.getSourceShipmentId(),
                receivable.getSalesOrderId(), receivable.getSalesOrderNo(),
                receivable.getCustomerId(), receivable.getCustomerCode(), receivable.getCustomerName(),
                receivable.getOriginalAmount(), receivable.getSettledAmount(),
                receivable.getOriginalAmount().subtract(receivable.getSettledAmount()),
                receivable.getStatus(), receivable.getVersion(),
                receivable.getCreatedAt(), receivable.getUpdatedAt());
    }

    private void applySort(LambdaQueryWrapper<Receivable> query, String sort) {
        String normalized = sort == null ? "createdat,desc" : sort.trim().toLowerCase(Locale.ROOT);
        boolean ascending = normalized.endsWith(",asc");
        String field = normalized.contains(",")
                ? normalized.substring(0, normalized.indexOf(',')) : normalized;
        switch (field) {
            case "updatedat" -> query.orderBy(true, ascending, Receivable::getUpdatedAt);
            case "receivableno" -> query.orderBy(true, ascending, Receivable::getReceivableNo);
            case "originalamount" -> query.orderBy(true, ascending, Receivable::getOriginalAmount);
            case "settledamount" -> query.orderBy(true, ascending, Receivable::getSettledAmount);
            case "status" -> query.orderBy(true, ascending, Receivable::getStatus);
            default -> query.orderBy(true, ascending, Receivable::getCreatedAt);
        }
    }
}
