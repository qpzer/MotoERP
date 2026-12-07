package com.motoerp.sales.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.sales.api.OpportunityDtos.ConvertRequest;
import com.motoerp.sales.api.OpportunityDtos.OpportunityRequest;
import com.motoerp.sales.api.OpportunityDtos.OpportunityResponse;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderResponse;
import com.motoerp.sales.domain.CrmCustomer;
import com.motoerp.sales.domain.CrmOpportunity;
import com.motoerp.sales.mapper.CrmCustomerMapper;
import com.motoerp.sales.mapper.CrmOpportunityMapper;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.Locale;

@Service
public class OpportunityService {

    private final CrmOpportunityMapper opportunities;
    private final CrmCustomerMapper customers;
    private final SalesOrderService salesOrders;

    public OpportunityService(CrmOpportunityMapper opportunities, CrmCustomerMapper customers,
                              SalesOrderService salesOrders) {
        this.opportunities = opportunities;
        this.customers = customers;
        this.salesOrders = salesOrders;
    }

    public PageResult<OpportunityResponse> list(int page, int size, String keyword, Long customerId,
                                                String status, String sort) {
        LambdaQueryWrapper<CrmOpportunity> query = Wrappers.<CrmOpportunity>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            String value = "%" + keyword.trim() + "%";
            query.and(wrapper -> wrapper.like(CrmOpportunity::getCode, value)
                    .or().like(CrmOpportunity::getName, value));
        }
        if (customerId != null) {
            query.eq(CrmOpportunity::getCustomerId, customerId);
        }
        if (status != null && !status.isBlank()) {
            query.eq(CrmOpportunity::getStatus, status);
        }
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("code,")) {
            query.orderBy(true, ascending, CrmOpportunity::getCode);
        } else if (sortKey.startsWith("name,")) {
            query.orderBy(true, ascending, CrmOpportunity::getName);
        } else if (sortKey.startsWith("expectedamount,")) {
            query.orderBy(true, ascending, CrmOpportunity::getExpectedAmount);
        } else if (sortKey.startsWith("updatedat,")) {
            query.orderBy(true, ascending, CrmOpportunity::getUpdatedAt);
        } else if (sortKey.startsWith("status,")) {
            query.orderBy(true, ascending, CrmOpportunity::getStatus);
        } else {
            query.orderBy(true, ascending, CrmOpportunity::getCreatedAt);
        }
        query.orderByDesc(CrmOpportunity::getId);
        Page<CrmOpportunity> result = opportunities.selectPage(new Page<>(page, size), query);
        return PageResult.of(result.getRecords().stream().map(this::response).toList(),
                page, size, result.getTotal());
    }

    public OpportunityResponse get(long id) {
        return response(entity(id));
    }

    public OpportunityResponse create(OpportunityRequest request, long userId) {
        requireActiveCustomer(request.customerId());
        CrmOpportunity opportunity = new CrmOpportunity();
        opportunity.setCode(request.code().trim().toUpperCase(Locale.ROOT));
        opportunity.setCustomerId(request.customerId());
        opportunity.setName(request.name().trim());
        opportunity.setExpectedAmount(amount(request.expectedAmount()));
        opportunity.setOwnerId(userId);
        opportunity.setStatus("OPEN");
        opportunity.setVersion(0);
        opportunities.insert(opportunity);
        return get(opportunity.getId());
    }

    public OpportunityResponse update(long id, OpportunityRequest request) {
        if (request.version() == null) {
            throw BusinessException.badRequest("version 不能为空");
        }
        CrmOpportunity opportunity = entity(id);
        requireActiveCustomer(request.customerId());
        opportunity.setCode(request.code().trim().toUpperCase(Locale.ROOT));
        opportunity.setCustomerId(request.customerId());
        opportunity.setName(request.name().trim());
        opportunity.setExpectedAmount(amount(request.expectedAmount()));
        opportunity.setVersion(request.version());
        opportunity.setCreatedAt(null);
        opportunity.setUpdatedAt(null);
        if (opportunities.updateById(opportunity) != 1) {
            throw BusinessException.conflict("商机已被其他请求修改，请刷新后重试");
        }
        return get(id);
    }

    public OpportunityResponse win(long id, Integer version) {
        if (opportunities.transitionOpen(id, "WON", version) != 1) {
            throw stateConflict(id);
        }
        return get(id);
    }

    public OpportunityResponse lose(long id, Integer version) {
        if (opportunities.transitionOpen(id, "LOST", version) != 1) {
            throw stateConflict(id);
        }
        return get(id);
    }

    @Transactional
    public SalesOrderResponse convert(long id, ConvertRequest request, long userId) {
        CrmOpportunity opportunity = opportunities.selectForUpdate(id);
        if (opportunity == null) {
            throw BusinessException.notFound("商机不存在");
        }
        if (!"OPEN".equals(opportunity.getStatus()) && !"WON".equals(opportunity.getStatus())) {
            throw BusinessException.conflict("CRM_OPPORTUNITY_NOT_CONVERTIBLE", "商机已输单，不能转单");
        }
        if (request.version() != null && !request.version().equals(opportunity.getVersion())) {
            throw BusinessException.conflict("商机已被其他请求修改，请刷新后重试");
        }
        if (salesOrders.existsByOpportunityId(id)) {
            throw BusinessException.conflict("CRM_OPPORTUNITY_ALREADY_CONVERTED", "该商机已转单");
        }
        if (opportunities.markWon(id, request.version()) != 1) {
            if (salesOrders.existsByOpportunityId(id)) {
                throw BusinessException.conflict("CRM_OPPORTUNITY_ALREADY_CONVERTED", "该商机已转单");
            }
            throw BusinessException.conflict("商机状态或版本已变化，请刷新后重试");
        }
        try {
            return salesOrders.createConverted(opportunity, request, userId);
        } catch (DuplicateKeyException ex) {
            throw BusinessException.conflict("CRM_OPPORTUNITY_ALREADY_CONVERTED", "该商机已转单");
        }
    }

    private BusinessException stateConflict(long id) {
        CrmOpportunity current = opportunities.selectById(id);
        if (current == null) {
            return BusinessException.notFound("商机不存在");
        }
        return BusinessException.conflict("CRM_OPPORTUNITY_STATE_CONFLICT", "商机状态或版本已变化，请刷新后重试");
    }

    private CrmOpportunity entity(long id) {
        CrmOpportunity opportunity = opportunities.selectById(id);
        if (opportunity == null) {
            throw BusinessException.notFound("商机不存在");
        }
        return opportunity;
    }

    private void requireActiveCustomer(long customerId) {
        CrmCustomer customer = customers.selectById(customerId);
        if (customer == null || !"ACTIVE".equals(customer.getStatus())) {
            throw BusinessException.badRequest("客户不存在或已停用");
        }
    }

    private BigDecimal amount(BigDecimal value) {
        return value.setScale(2, RoundingMode.HALF_UP);
    }

    private OpportunityResponse response(CrmOpportunity value) {
        return new OpportunityResponse(value.getId(), value.getCode(), value.getCustomerId(),
                value.getName(), value.getExpectedAmount(), value.getOwnerId(), value.getStatus(),
                value.getVersion(), value.getCreatedAt(), value.getUpdatedAt());
    }
}
