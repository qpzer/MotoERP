package com.motoerp.accounting.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.accounting.api.AccountingDtos.SettlementResponse;
import com.motoerp.accounting.domain.Settlement;
import com.motoerp.accounting.mapper.SettlementMapper;
import com.motoerp.common.api.PageResult;
import org.springframework.stereotype.Service;

import java.util.List;
import java.util.Locale;

@Service
public class SettlementQueryService {

    private final SettlementMapper settlements;

    public SettlementQueryService(SettlementMapper settlements) {
        this.settlements = settlements;
    }

    public PageResult<SettlementResponse> list(int page, int size, String keyword, String settlementType,
                                               Long targetId, String sort) {
        LambdaQueryWrapper<Settlement> query = Wrappers.<Settlement>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            String value = "%" + keyword.trim() + "%";
            query.and(w -> w.like(Settlement::getSettlementNo, value)
                    .or().like(Settlement::getRequestId, value));
        }
        if (settlementType != null && !settlementType.isBlank()) {
            query.eq(Settlement::getSettlementType, settlementType);
        }
        if (targetId != null) {
            query.eq(Settlement::getTargetId, targetId);
        }
        applySort(query, sort);
        query.orderByDesc(Settlement::getId);
        Page<Settlement> result = settlements.selectPage(new Page<>(page, size), query);
        List<SettlementResponse> content = result.getRecords().stream()
                .map(SettlementMapping::response).toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    private void applySort(LambdaQueryWrapper<Settlement> query, String sort) {
        String normalized = sort == null ? "createdat,desc" : sort.trim().toLowerCase(Locale.ROOT);
        boolean ascending = normalized.endsWith(",asc");
        String field = normalized.contains(",")
                ? normalized.substring(0, normalized.indexOf(',')) : normalized;
        switch (field) {
            case "updatedat" -> query.orderBy(true, ascending, Settlement::getUpdatedAt);
            case "settlementno" -> query.orderBy(true, ascending, Settlement::getSettlementNo);
            case "amount" -> query.orderBy(true, ascending, Settlement::getAmount);
            case "paidat" -> query.orderBy(true, ascending, Settlement::getPaidAt);
            default -> query.orderBy(true, ascending, Settlement::getCreatedAt);
        }
    }
}
