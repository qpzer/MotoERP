package com.motoerp.sales.service;

import com.alibaba.csp.sentinel.annotation.SentinelResource;
import com.alibaba.csp.sentinel.slots.block.BlockException;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.sales.api.CustomerDtos.CustomerRequest;
import com.motoerp.sales.api.CustomerDtos.CustomerResponse;
import com.motoerp.sales.domain.CrmCustomer;
import com.motoerp.sales.mapper.CrmCustomerMapper;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;

import java.util.Locale;

@Service
public class CustomerService {

    private final CrmCustomerMapper mapper;
    private final SentinelSlowQueryDemo slowQueryDemo;

    public CustomerService(CrmCustomerMapper mapper, SentinelSlowQueryDemo slowQueryDemo) {
        this.mapper = mapper;
        this.slowQueryDemo = slowQueryDemo;
    }

    @SentinelResource(value = "erp-sales:customer:query", blockHandler = "customerQueryBlocked")
    public PageResult<CustomerResponse> list(int page, int size, String keyword, String status, String sort) {
        slowQueryDemo.pauseIfConfigured();
        LambdaQueryWrapper<CrmCustomer> query = Wrappers.<CrmCustomer>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            String value = "%" + keyword.trim() + "%";
            query.and(wrapper -> wrapper.like(CrmCustomer::getCode, value).or().like(CrmCustomer::getName, value));
        }
        if (status != null && !status.isBlank()) {
            query.eq(CrmCustomer::getStatus, status);
        }
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("code,")) {
            query.orderBy(true, ascending, CrmCustomer::getCode);
        } else if (sortKey.startsWith("name,")) {
            query.orderBy(true, ascending, CrmCustomer::getName);
        } else {
            query.orderBy(true, ascending, CrmCustomer::getCreatedAt);
        }
        Page<CrmCustomer> result = mapper.selectPage(new Page<>(page, size), query);
        return PageResult.of(result.getRecords().stream().map(this::response).toList(), page, size, result.getTotal());
    }

    public PageResult<CustomerResponse> customerQueryBlocked(int page, int size, String keyword, String status,
                                                             String sort, BlockException ex) {
        throw new BusinessException(HttpStatus.SERVICE_UNAVAILABLE, "DEPENDENCY_UNAVAILABLE",
                "客户查询暂不可用，请稍后重试");
    }

    public CustomerResponse get(long id) {
        return response(entity(id));
    }

    public CustomerResponse create(CustomerRequest request, long userId) {
        CrmCustomer customer = new CrmCustomer();
        apply(customer, request);
        customer.setOwnerId(userId);
        customer.setVersion(0);
        mapper.insert(customer);
        return get(customer.getId());
    }

    public CustomerResponse update(long id, CustomerRequest request) {
        if (request.version() == null) {
            throw BusinessException.badRequest("version 不能为空");
        }
        CrmCustomer customer = entity(id);
        Long ownerId = customer.getOwnerId();
        apply(customer, request);
        customer.setOwnerId(ownerId);
        customer.setCreatedAt(null);
        customer.setUpdatedAt(null);
        if (mapper.updateById(customer) != 1) {
            throw BusinessException.conflict("客户已被其他请求修改，请刷新后重试");
        }
        return get(id);
    }

    private CrmCustomer entity(long id) {
        CrmCustomer customer = mapper.selectById(id);
        if (customer == null) {
            throw BusinessException.notFound("客户不存在");
        }
        return customer;
    }

    private void apply(CrmCustomer customer, CustomerRequest request) {
        customer.setCode(request.code().trim().toUpperCase(Locale.ROOT));
        customer.setName(request.name().trim());
        customer.setPhone(trim(request.phone()));
        customer.setEmail(trim(request.email()));
        customer.setAddress(trim(request.address()));
        customer.setStatus(request.status());
        if (request.version() != null) {
            customer.setVersion(request.version());
        }
    }

    private String trim(String value) {
        return value == null || value.isBlank() ? null : value.trim();
    }

    private CustomerResponse response(CrmCustomer value) {
        return new CustomerResponse(value.getId(), value.getCode(), value.getName(), value.getPhone(),
                value.getEmail(), value.getAddress(), value.getOwnerId(), value.getStatus(), value.getVersion(),
                value.getCreatedAt(), value.getUpdatedAt());
    }
}
