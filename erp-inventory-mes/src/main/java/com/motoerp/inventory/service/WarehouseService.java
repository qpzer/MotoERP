package com.motoerp.inventory.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.inventory.api.WarehouseDtos.WarehouseRequest;
import com.motoerp.inventory.api.WarehouseDtos.WarehouseResponse;
import com.motoerp.inventory.domain.InvWarehouse;
import com.motoerp.inventory.mapper.InvWarehouseMapper;
import org.springframework.stereotype.Service;

import java.util.Locale;

@Service
public class WarehouseService {

    private final InvWarehouseMapper mapper;

    public WarehouseService(InvWarehouseMapper mapper) {
        this.mapper = mapper;
    }

    public PageResult<WarehouseResponse> list(int page, int size, String keyword, String status, String sort) {
        LambdaQueryWrapper<InvWarehouse> query = Wrappers.<InvWarehouse>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            String value = "%" + keyword.trim() + "%";
            query.and(wrapper -> wrapper.like(InvWarehouse::getCode, value).or().like(InvWarehouse::getName, value));
        }
        if (status != null && !status.isBlank()) {
            query.eq(InvWarehouse::getStatus, status);
        }
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("code,")) {
            query.orderBy(true, ascending, InvWarehouse::getCode);
        } else if (sortKey.startsWith("name,")) {
            query.orderBy(true, ascending, InvWarehouse::getName);
        } else {
            query.orderBy(true, ascending, InvWarehouse::getCreatedAt);
        }
        Page<InvWarehouse> result = mapper.selectPage(new Page<>(page, size), query);
        return PageResult.of(result.getRecords().stream().map(this::response).toList(), page, size, result.getTotal());
    }

    public WarehouseResponse get(long id) {
        return response(entity(id));
    }

    public WarehouseResponse create(WarehouseRequest request) {
        InvWarehouse warehouse = new InvWarehouse();
        apply(warehouse, request);
        warehouse.setVersion(0);
        mapper.insert(warehouse);
        return get(warehouse.getId());
    }

    public WarehouseResponse update(long id, WarehouseRequest request) {
        if (request.version() == null) {
            throw BusinessException.badRequest("version 不能为空");
        }
        InvWarehouse warehouse = entity(id);
        apply(warehouse, request);
        warehouse.setCreatedAt(null);
        warehouse.setUpdatedAt(null);
        if (mapper.updateById(warehouse) != 1) {
            throw BusinessException.conflict("仓库已被其他请求修改，请刷新后重试");
        }
        return get(id);
    }

    private InvWarehouse entity(long id) {
        InvWarehouse warehouse = mapper.selectById(id);
        if (warehouse == null) {
            throw BusinessException.notFound("仓库不存在");
        }
        return warehouse;
    }

    private void apply(InvWarehouse warehouse, WarehouseRequest request) {
        warehouse.setCode(request.code().trim().toUpperCase(Locale.ROOT));
        warehouse.setName(request.name().trim());
        warehouse.setLocation(trim(request.location()));
        warehouse.setStatus(request.status());
        if (request.version() != null) {
            warehouse.setVersion(request.version());
        }
    }

    private String trim(String value) {
        return value == null || value.isBlank() ? null : value.trim();
    }

    private WarehouseResponse response(InvWarehouse value) {
        return new WarehouseResponse(value.getId(), value.getCode(), value.getName(), value.getLocation(),
                value.getStatus(), value.getVersion(), value.getCreatedAt(), value.getUpdatedAt());
    }
}
