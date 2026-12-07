package com.motoerp.sales.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.sales.api.FollowUpDtos.FollowUpRequest;
import com.motoerp.sales.api.FollowUpDtos.FollowUpResponse;
import com.motoerp.sales.domain.CrmCustomer;
import com.motoerp.sales.domain.CrmFollowUp;
import com.motoerp.sales.domain.CrmOpportunity;
import com.motoerp.sales.mapper.CrmCustomerMapper;
import com.motoerp.sales.mapper.CrmFollowUpMapper;
import com.motoerp.sales.mapper.CrmOpportunityMapper;
import org.springframework.stereotype.Service;

import java.util.Locale;

@Service
public class FollowUpService {

    private final CrmFollowUpMapper followUps;
    private final CrmCustomerMapper customers;
    private final CrmOpportunityMapper opportunities;

    public FollowUpService(CrmFollowUpMapper followUps, CrmCustomerMapper customers,
                           CrmOpportunityMapper opportunities) {
        this.followUps = followUps;
        this.customers = customers;
        this.opportunities = opportunities;
    }

    public PageResult<FollowUpResponse> list(int page, int size, Long customerId, Long opportunityId,
                                             String sort) {
        LambdaQueryWrapper<CrmFollowUp> query = Wrappers.<CrmFollowUp>lambdaQuery();
        if (customerId != null) {
            query.eq(CrmFollowUp::getCustomerId, customerId);
        }
        if (opportunityId != null) {
            query.eq(CrmFollowUp::getOpportunityId, opportunityId);
        }
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("createdat,")) {
            query.orderBy(true, ascending, CrmFollowUp::getCreatedAt);
        } else {
            query.orderBy(true, ascending, CrmFollowUp::getFollowedAt);
        }
        query.orderByAsc(CrmFollowUp::getId);
        Page<CrmFollowUp> result = followUps.selectPage(new Page<>(page, size), query);
        return PageResult.of(result.getRecords().stream().map(this::response).toList(),
                page, size, result.getTotal());
    }

    public FollowUpResponse create(FollowUpRequest request, long userId) {
        CrmCustomer customer = customers.selectById(request.customerId());
        if (customer == null) {
            throw BusinessException.badRequest("客户不存在");
        }
        if (request.opportunityId() != null) {
            CrmOpportunity opportunity = opportunities.selectById(request.opportunityId());
            if (opportunity == null) {
                throw BusinessException.badRequest("商机不存在");
            }
            if (!request.customerId().equals(opportunity.getCustomerId())) {
                throw BusinessException.badRequest("商机不属于该客户");
            }
        }
        CrmFollowUp followUp = new CrmFollowUp();
        followUp.setCustomerId(request.customerId());
        followUp.setOpportunityId(request.opportunityId());
        followUp.setContent(request.content().trim());
        followUp.setFollowedAt(request.followedAt());
        followUp.setCreatedBy(userId);
        followUps.insert(followUp);
        return response(followUps.selectById(followUp.getId()));
    }

    private FollowUpResponse response(CrmFollowUp value) {
        return new FollowUpResponse(value.getId(), value.getCustomerId(), value.getOpportunityId(),
                value.getContent(), value.getFollowedAt(), value.getCreatedBy(), value.getCreatedAt());
    }
}
