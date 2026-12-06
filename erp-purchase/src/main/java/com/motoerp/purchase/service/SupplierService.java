package com.motoerp.purchase.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.purchase.api.SupplierDtos.SupplierRequest;
import com.motoerp.purchase.api.SupplierDtos.SupplierResponse;
import com.motoerp.purchase.domain.PurSupplier;
import com.motoerp.purchase.mapper.PurSupplierMapper;
import org.springframework.stereotype.Service;

import java.util.Locale;

@Service
public class SupplierService {

    private final PurSupplierMapper mapper;

    public SupplierService(PurSupplierMapper mapper) {
        this.mapper = mapper;
    }

    public PageResult<SupplierResponse> list(int page, int size, String keyword, String status, String sort) {
        LambdaQueryWrapper<PurSupplier> query = Wrappers.<PurSupplier>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            String value = "%" + keyword.trim() + "%";
            query.and(wrapper -> wrapper.like(PurSupplier::getCode, value).or().like(PurSupplier::getName, value));
        }
        if (status != null && !status.isBlank()) {
            query.eq(PurSupplier::getStatus, status);
        }
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("code,")) {
            query.orderBy(true, ascending, PurSupplier::getCode);
        } else if (sortKey.startsWith("name,")) {
            query.orderBy(true, ascending, PurSupplier::getName);
        } else {
            query.orderBy(true, ascending, PurSupplier::getCreatedAt);
        }
        Page<PurSupplier> result = mapper.selectPage(new Page<>(page, size), query);
        return PageResult.of(result.getRecords().stream().map(this::response).toList(), page, size, result.getTotal());
    }

    public SupplierResponse get(long id) {
        return response(entity(id));
    }

    public SupplierResponse create(SupplierRequest request) {
        PurSupplier supplier = new PurSupplier();
        apply(supplier, request);
        supplier.setVersion(0);
        mapper.insert(supplier);
        return get(supplier.getId());
    }

    public SupplierResponse update(long id, SupplierRequest request) {
        if (request.version() == null) {
            throw BusinessException.badRequest("version 不能为空");
        }
        PurSupplier supplier = entity(id);
        apply(supplier, request);
        supplier.setCreatedAt(null);
        supplier.setUpdatedAt(null);
        if (mapper.updateById(supplier) != 1) {
            throw BusinessException.conflict("供应商已被其他请求修改，请刷新后重试");
        }
        return get(id);
    }

    private PurSupplier entity(long id) {
        PurSupplier supplier = mapper.selectById(id);
        if (supplier == null) {
            throw BusinessException.notFound("供应商不存在");
        }
        return supplier;
    }

    private void apply(PurSupplier supplier, SupplierRequest request) {
        supplier.setCode(request.code().trim().toUpperCase(Locale.ROOT));
        supplier.setName(request.name().trim());
        supplier.setContactName(trim(request.contactName()));
        supplier.setPhone(trim(request.phone()));
        supplier.setEmail(trim(request.email()));
        supplier.setAddress(trim(request.address()));
        supplier.setStatus(request.status());
        if (request.version() != null) {
            supplier.setVersion(request.version());
        }
    }

    private String trim(String value) {
        return value == null || value.isBlank() ? null : value.trim();
    }

    private SupplierResponse response(PurSupplier value) {
        return new SupplierResponse(value.getId(), value.getCode(), value.getName(), value.getContactName(),
                value.getPhone(), value.getEmail(), value.getAddress(), value.getStatus(), value.getVersion(),
                value.getCreatedAt(), value.getUpdatedAt());
    }
}
