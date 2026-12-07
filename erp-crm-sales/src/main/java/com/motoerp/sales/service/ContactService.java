package com.motoerp.sales.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.sales.api.ContactDtos.ContactRequest;
import com.motoerp.sales.api.ContactDtos.ContactResponse;
import com.motoerp.sales.domain.CrmContact;
import com.motoerp.sales.domain.CrmCustomer;
import com.motoerp.sales.mapper.CrmContactMapper;
import com.motoerp.sales.mapper.CrmCustomerMapper;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.Locale;

@Service
public class ContactService {

    private final CrmContactMapper contacts;
    private final CrmCustomerMapper customers;

    public ContactService(CrmContactMapper contacts, CrmCustomerMapper customers) {
        this.contacts = contacts;
        this.customers = customers;
    }

    public PageResult<ContactResponse> list(long customerId, int page, int size, String sort) {
        if (customers.selectById(customerId) == null) {
            throw BusinessException.notFound("客户不存在");
        }
        LambdaQueryWrapper<CrmContact> query = Wrappers.<CrmContact>lambdaQuery()
                .eq(CrmContact::getCustomerId, customerId);
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("name,")) {
            query.orderBy(true, ascending, CrmContact::getName);
        } else if (sortKey.startsWith("isprimary,")) {
            query.orderBy(true, ascending, CrmContact::getIsPrimary);
        } else {
            query.orderBy(true, ascending, CrmContact::getCreatedAt);
        }
        query.orderByAsc(CrmContact::getId);
        Page<CrmContact> result = contacts.selectPage(new Page<>(page, size), query);
        return PageResult.of(result.getRecords().stream().map(this::response).toList(),
                page, size, result.getTotal());
    }

    @Transactional
    public ContactResponse create(long customerId, ContactRequest request) {
        CrmCustomer customer = customers.selectForUpdate(customerId);
        if (customer == null) {
            throw BusinessException.notFound("客户不存在");
        }
        boolean primary = Boolean.TRUE.equals(request.isPrimary());
        if (primary) {
            contacts.clearPrimary(customerId);
        }
        CrmContact contact = new CrmContact();
        contact.setCustomerId(customerId);
        contact.setName(request.name().trim());
        contact.setPhone(trim(request.phone()));
        contact.setEmail(trim(request.email()));
        contact.setPosition(trim(request.position()));
        contact.setIsPrimary(primary);
        contacts.insert(contact);
        return response(contacts.selectById(contact.getId()));
    }

    private String trim(String value) {
        return value == null || value.isBlank() ? null : value.trim();
    }

    private ContactResponse response(CrmContact value) {
        return new ContactResponse(value.getId(), value.getCustomerId(), value.getName(), value.getPhone(),
                value.getEmail(), value.getPosition(), value.getIsPrimary(), value.getCreatedAt(),
                value.getUpdatedAt());
    }
}
