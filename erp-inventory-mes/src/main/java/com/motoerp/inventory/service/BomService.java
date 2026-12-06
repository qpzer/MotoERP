package com.motoerp.inventory.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.inventory.api.BomDtos.BomLineRequest;
import com.motoerp.inventory.api.BomDtos.BomLineResponse;
import com.motoerp.inventory.api.BomDtos.BomRequest;
import com.motoerp.inventory.api.BomDtos.BomResponse;
import com.motoerp.inventory.domain.InvItem;
import com.motoerp.inventory.domain.MesBom;
import com.motoerp.inventory.domain.MesBomLine;
import com.motoerp.inventory.mapper.InvItemMapper;
import com.motoerp.inventory.mapper.MesBomLineMapper;
import com.motoerp.inventory.mapper.MesBomMapper;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.ArrayList;
import java.util.Collection;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.function.Function;
import java.util.stream.Collectors;

@Service
public class BomService {

    private static final Set<String> PRODUCT_TYPES = Set.of("COMPONENT", "FINISHED_GOOD");
    private static final Set<String> COMPONENT_TYPES = Set.of("RAW_MATERIAL", "COMPONENT");

    private final MesBomMapper boms;
    private final MesBomLineMapper lines;
    private final InvItemMapper items;

    public BomService(MesBomMapper boms, MesBomLineMapper lines, InvItemMapper items) {
        this.boms = boms;
        this.lines = lines;
        this.items = items;
    }

    public PageResult<BomResponse> list(int page, int size, String keyword, String status, String sort) {
        LambdaQueryWrapper<MesBom> query = Wrappers.<MesBom>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            String trimmed = keyword.trim();
            String value = "%" + trimmed + "%";
            List<Long> productIds = items.selectList(Wrappers.<InvItem>lambdaQuery()
                            .like(InvItem::getCode, value).or().like(InvItem::getName, value))
                    .stream().map(InvItem::getId).toList();
            Integer bomVersion = trimmed.matches("\\d{1,9}") ? Integer.valueOf(trimmed) : null;
            if (productIds.isEmpty() && bomVersion == null) {
                return PageResult.of(List.of(), page, size, 0);
            }
            query.and(wrapper -> {
                if (!productIds.isEmpty() && bomVersion != null) {
                    wrapper.in(MesBom::getProductItemId, productIds).or().eq(MesBom::getBomVersion, bomVersion);
                } else if (!productIds.isEmpty()) {
                    wrapper.in(MesBom::getProductItemId, productIds);
                } else {
                    wrapper.eq(MesBom::getBomVersion, bomVersion);
                }
            });
        }
        if (status != null && !status.isBlank()) {
            query.eq(MesBom::getStatus, status);
        }
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("bomversion,")) {
            query.orderBy(true, ascending, MesBom::getBomVersion);
        } else if (sortKey.startsWith("updatedat,")) {
            query.orderBy(true, ascending, MesBom::getUpdatedAt);
        } else if (sortKey.startsWith("status,")) {
            query.orderBy(true, ascending, MesBom::getStatus);
        } else {
            query.orderBy(true, ascending, MesBom::getCreatedAt);
        }
        Page<MesBom> result = boms.selectPage(new Page<>(page, size), query);
        List<Long> bomIds = result.getRecords().stream().map(MesBom::getId).toList();
        List<MesBomLine> allLines = bomIds.isEmpty() ? List.of()
                : lines.selectList(Wrappers.<MesBomLine>lambdaQuery()
                        .in(MesBomLine::getBomId, bomIds).orderByAsc(MesBomLine::getLineNo));
        Map<Long, List<MesBomLine>> linesByBom = allLines.stream()
                .collect(Collectors.groupingBy(MesBomLine::getBomId));
        Map<Long, InvItem> products = itemMap(result.getRecords().stream()
                .map(MesBom::getProductItemId).toList());
        Map<Long, InvItem> components = itemMap(allLines.stream()
                .map(MesBomLine::getComponentItemId).toList());
        List<BomResponse> content = result.getRecords().stream()
                .map(bom -> response(bom, linesByBom.getOrDefault(bom.getId(), List.of()),
                        products, components)).toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    public BomResponse get(long id) {
        MesBom bom = entity(id);
        return response(bom, bomLines(id), Map.of());
    }

    @Transactional
    public BomResponse create(BomRequest request) {
        validateProduct(request.productItemId());
        List<BomLineRequest> requestedLines = validateLines(request.productItemId(), request.lines());
        validateVersion(request.bomVersion());
        if (boms.selectCount(Wrappers.<MesBom>lambdaQuery()
                .eq(MesBom::getProductItemId, request.productItemId())
                .eq(MesBom::getBomVersion, request.bomVersion())) > 0) {
            throw BusinessException.conflict("MES_BOM_VERSION_CONFLICT", "该产品已存在相同版本的 BOM");
        }
        MesBom bom = new MesBom();
        bom.setProductItemId(request.productItemId());
        bom.setBomVersion(request.bomVersion());
        bom.setStatus("DRAFT");
        bom.setRemark(trim(request.remark()));
        bom.setVersion(0);
        boms.insert(bom);
        insertLines(bom.getId(), requestedLines);
        return get(bom.getId());
    }

    @Transactional
    public BomResponse update(long id, BomRequest request) {
        if (request.version() == null) {
            throw BusinessException.badRequest("version 不能为空");
        }
        MesBom bom = entity(id);
        if (!"DRAFT".equals(bom.getStatus())) {
            throw BusinessException.conflict("MES_BOM_NOT_DRAFT", "只有草稿状态的 BOM 可以修改");
        }
        validateProduct(request.productItemId());
        List<BomLineRequest> requestedLines = validateLines(request.productItemId(), request.lines());
        validateVersion(request.bomVersion());
        if (boms.selectCount(Wrappers.<MesBom>lambdaQuery()
                .eq(MesBom::getProductItemId, request.productItemId())
                .eq(MesBom::getBomVersion, request.bomVersion())
                .ne(MesBom::getId, id)) > 0) {
            throw BusinessException.conflict("MES_BOM_VERSION_CONFLICT", "该产品已存在相同版本的 BOM");
        }
        bom.setProductItemId(request.productItemId());
        bom.setBomVersion(request.bomVersion());
        bom.setRemark(trim(request.remark()));
        bom.setVersion(request.version());
        bom.setCreatedAt(null);
        bom.setUpdatedAt(null);
        if (boms.updateById(bom) != 1) {
            throw BusinessException.conflict("BOM 已被其他请求修改，请刷新后重试");
        }
        lines.delete(Wrappers.<MesBomLine>lambdaQuery().eq(MesBomLine::getBomId, id));
        insertLines(id, requestedLines);
        return get(id);
    }

    @Transactional
    public BomResponse activate(long id, Integer version) {
        // Lock order: BOM row, then product row. The first consistent read must
        // happen after the product lock so a waiter sees the committed ACTIVE row.
        MesBom bom = boms.selectForUpdate(id);
        if (bom == null) {
            throw BusinessException.notFound("BOM 不存在");
        }
        if (!"DRAFT".equals(bom.getStatus())) {
            throw BusinessException.conflict("MES_BOM_NOT_DRAFT", "只有草稿状态的 BOM 可以生效");
        }
        InvItem product = items.selectForUpdate(bom.getProductItemId());
        if (product == null) {
            throw BusinessException.badRequest("BOM 产品不存在");
        }
        requireProduct(product);
        List<MesBomLine> bomLines = bomLines(id);
        if (bomLines.isEmpty()) {
            throw BusinessException.conflict("MES_BOM_EMPTY", "BOM 至少需要一行物料才能生效");
        }
        validatePersistedLines(product.getId(), bomLines);
        if (boms.selectCount(Wrappers.<MesBom>lambdaQuery()
                .eq(MesBom::getProductItemId, bom.getProductItemId())
                .eq(MesBom::getStatus, "ACTIVE")
                .ne(MesBom::getId, id)) > 0) {
            throw BusinessException.conflict("MES_BOM_ACTIVE_EXISTS", "同产品已有生效版本，请先作废旧版本");
        }
        requireVersion(bom.getVersion(), version);
        bom.setStatus("ACTIVE");
        bom.setCreatedAt(null);
        bom.setUpdatedAt(null);
        if (boms.updateById(bom) != 1) {
            throw BusinessException.conflict("BOM 已被其他请求修改，请刷新后重试");
        }
        return get(id);
    }

    @Transactional
    public BomResponse obsolete(long id, Integer version) {
        MesBom bom = entity(id);
        if (!"ACTIVE".equals(bom.getStatus())) {
            throw BusinessException.conflict("MES_BOM_NOT_ACTIVE", "只有生效状态的 BOM 可以作废");
        }
        requireVersion(bom.getVersion(), version);
        bom.setStatus("OBSOLETE");
        bom.setCreatedAt(null);
        bom.setUpdatedAt(null);
        if (boms.updateById(bom) != 1) {
            throw BusinessException.conflict("BOM 已被其他请求修改，请刷新后重试");
        }
        return get(id);
    }

    private MesBom entity(long id) {
        MesBom bom = boms.selectById(id);
        if (bom == null) {
            throw BusinessException.notFound("BOM 不存在");
        }
        return bom;
    }

    private List<MesBomLine> bomLines(long bomId) {
        return lines.selectList(Wrappers.<MesBomLine>lambdaQuery()
                .eq(MesBomLine::getBomId, bomId).orderByAsc(MesBomLine::getLineNo));
    }

    private void validateProduct(Long productItemId) {
        if (productItemId == null) {
            throw BusinessException.badRequest("productItemId 不能为空");
        }
        InvItem product = items.selectById(productItemId);
        if (product == null) {
            throw BusinessException.badRequest("产品不存在");
        }
        requireProduct(product);
    }

    private void requireProduct(InvItem product) {
        if (!"ACTIVE".equals(product.getStatus()) || !PRODUCT_TYPES.contains(product.getItemType())) {
            throw BusinessException.badRequest("产品必须是启用的组件或产成品");
        }
    }

    private void validateVersion(Integer bomVersion) {
        if (bomVersion == null || bomVersion < 1) {
            throw BusinessException.badRequest("bomVersion 必须大于 0");
        }
    }

    private List<BomLineRequest> validateLines(Long productItemId, List<BomLineRequest> requested) {
        List<BomLineRequest> source = requested == null ? List.of() : requested;
        Set<Long> componentIds = new HashSet<>();
        for (BomLineRequest line : source) {
            if (line == null || line.componentItemId() == null) {
                throw BusinessException.badRequest("组件 productItemId 不能为空");
            }
            if (line.quantity() == null || line.quantity().signum() <= 0) {
                throw BusinessException.badRequest("组件数量必须大于 0");
            }
            if (line.componentItemId().equals(productItemId)) {
                throw BusinessException.badRequest("组件不能与 BOM 产品相同");
            }
            if (!componentIds.add(line.componentItemId())) {
                throw BusinessException.badRequest("同一组件不能重复出现在 BOM 中");
            }
            InvItem component = items.selectById(line.componentItemId());
            requireComponent(component);
        }
        return source;
    }

    private void validatePersistedLines(Long productItemId, List<MesBomLine> bomLines) {
        Set<Long> componentIds = new HashSet<>();
        for (MesBomLine line : bomLines) {
            if (line.getComponentItemId().equals(productItemId)) {
                throw BusinessException.badRequest("组件不能与 BOM 产品相同");
            }
            if (!componentIds.add(line.getComponentItemId())) {
                throw BusinessException.badRequest("同一组件不能重复出现在 BOM 中");
            }
            if (line.getQuantity() == null || line.getQuantity().signum() <= 0) {
                throw BusinessException.badRequest("组件数量必须大于 0");
            }
            requireComponent(items.selectById(line.getComponentItemId()));
        }
    }

    private void requireComponent(InvItem component) {
        if (component == null) {
            throw BusinessException.badRequest("组件产品不存在");
        }
        if (!"ACTIVE".equals(component.getStatus()) || !COMPONENT_TYPES.contains(component.getItemType())) {
            throw BusinessException.badRequest("组件必须是启用的原材料或组件");
        }
    }

    private void requireVersion(Integer current, Integer requested) {
        if (requested != null && !requested.equals(current)) {
            throw BusinessException.conflict("BOM 已被其他请求修改，请刷新后重试");
        }
    }

    private void insertLines(long bomId, List<BomLineRequest> requested) {
        int lineNo = 1;
        for (BomLineRequest value : requested) {
            MesBomLine line = new MesBomLine();
            line.setBomId(bomId);
            line.setLineNo(lineNo++);
            line.setComponentItemId(value.componentItemId());
            line.setQuantity(value.quantity());
            lines.insert(line);
        }
    }

    private BomResponse response(MesBom bom, List<MesBomLine> bomLines, Map<Long, InvItem> knownProducts) {
        return response(bom, bomLines, knownProducts, itemMap(bomLines.stream()
                .map(MesBomLine::getComponentItemId).toList()));
    }

    private BomResponse response(MesBom bom, List<MesBomLine> bomLines, Map<Long, InvItem> knownProducts,
                                 Map<Long, InvItem> components) {
        InvItem product = knownProducts.get(bom.getProductItemId());
        if (product == null) {
            product = items.selectById(bom.getProductItemId());
        }
        List<BomLineResponse> values = new ArrayList<>();
        for (MesBomLine line : bomLines) {
            InvItem component = components.get(line.getComponentItemId());
            values.add(new BomLineResponse(line.getId(), line.getLineNo(), line.getComponentItemId(),
                    component == null ? null : component.getCode(),
                    component == null ? null : component.getName(),
                    component == null ? null : component.getUnit(), line.getQuantity()));
        }
        return new BomResponse(bom.getId(), bom.getProductItemId(),
                product == null ? null : product.getCode(), product == null ? null : product.getName(),
                bom.getBomVersion(), bom.getStatus(), bom.getRemark(), bom.getVersion(),
                bom.getCreatedAt(), bom.getUpdatedAt(), values);
    }

    private Map<Long, InvItem> itemMap(Collection<Long> ids) {
        List<Long> distinct = ids.stream().filter(java.util.Objects::nonNull).distinct().toList();
        if (distinct.isEmpty()) {
            return Map.of();
        }
        return items.selectByIds(distinct).stream()
                .collect(Collectors.toMap(InvItem::getId, Function.identity()));
    }

    private String trim(String value) {
        return value == null || value.isBlank() ? null : value.trim();
    }
}
