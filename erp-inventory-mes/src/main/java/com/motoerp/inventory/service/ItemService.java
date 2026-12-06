package com.motoerp.inventory.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.inventory.api.ItemDtos.ItemRequest;
import com.motoerp.inventory.api.ItemDtos.ItemResponse;
import com.motoerp.inventory.domain.InvItem;
import com.motoerp.inventory.mapper.InvItemMapper;
import org.springframework.stereotype.Service;

import java.util.Locale;

@Service
public class ItemService {

    private final InvItemMapper mapper;

    public ItemService(InvItemMapper mapper) {
        this.mapper = mapper;
    }

    public PageResult<ItemResponse> list(int page, int size, String keyword, String status,
                                         String itemType, String sort) {
        LambdaQueryWrapper<InvItem> query = Wrappers.<InvItem>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            String value = "%" + keyword.trim() + "%";
            query.and(wrapper -> wrapper.like(InvItem::getCode, value).or().like(InvItem::getName, value));
        }
        if (status != null && !status.isBlank()) {
            query.eq(InvItem::getStatus, status);
        }
        if (itemType != null && !itemType.isBlank()) {
            query.eq(InvItem::getItemType, itemType);
        }
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("code,")) {
            query.orderBy(true, ascending, InvItem::getCode);
        } else if (sortKey.startsWith("name,")) {
            query.orderBy(true, ascending, InvItem::getName);
        } else if (sortKey.startsWith("itemtype,")) {
            query.orderBy(true, ascending, InvItem::getItemType);
        } else {
            query.orderBy(true, ascending, InvItem::getCreatedAt);
        }
        Page<InvItem> result = mapper.selectPage(new Page<>(page, size), query);
        return PageResult.of(result.getRecords().stream().map(this::response).toList(), page, size, result.getTotal());
    }

    public ItemResponse get(long id) {
        return response(entity(id));
    }

    public ItemResponse create(ItemRequest request) {
        InvItem item = new InvItem();
        apply(item, request);
        item.setVersion(0);
        mapper.insert(item);
        return get(item.getId());
    }

    public ItemResponse update(long id, ItemRequest request) {
        if (request.version() == null) {
            throw BusinessException.badRequest("version 不能为空");
        }
        InvItem item = entity(id);
        apply(item, request);
        item.setCreatedAt(null);
        item.setUpdatedAt(null);
        if (mapper.updateById(item) != 1) {
            throw BusinessException.conflict("产品已被其他请求修改，请刷新后重试");
        }
        return get(id);
    }

    private InvItem entity(long id) {
        InvItem item = mapper.selectById(id);
        if (item == null) {
            throw BusinessException.notFound("产品不存在");
        }
        return item;
    }

    private void apply(InvItem item, ItemRequest request) {
        item.setCode(request.code().trim().toUpperCase(Locale.ROOT));
        item.setName(request.name().trim());
        item.setItemType(request.itemType());
        item.setUnit(request.unit().trim());
        item.setStatus(request.status());
        if (request.version() != null) {
            item.setVersion(request.version());
        }
    }

    private ItemResponse response(InvItem value) {
        return new ItemResponse(value.getId(), value.getCode(), value.getName(), value.getItemType(),
                value.getUnit(), value.getStatus(), value.getVersion(), value.getCreatedAt(), value.getUpdatedAt());
    }
}
