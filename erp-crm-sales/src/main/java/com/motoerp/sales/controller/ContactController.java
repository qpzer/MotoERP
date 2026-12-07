package com.motoerp.sales.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.sales.api.ContactDtos.ContactCreateCommand;
import com.motoerp.sales.api.ContactDtos.ContactRequest;
import com.motoerp.sales.api.ContactDtos.ContactResponse;
import com.motoerp.sales.service.ContactService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.Pattern;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@Validated
@RestController
@RequestMapping("/customers/{customerId}/contacts")
@PreAuthorize("hasAuthority('crm:contact:read')")
public class ContactController {

    private final ContactService contacts;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public ContactController(ContactService contacts, IdempotencyService idempotency, ApiResponses responses) {
        this.contacts = contacts;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<ContactResponse>>> list(
            @PathVariable long customerId,
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|name|isPrimary),(asc|desc)") String sort) {
        return responses.ok(contacts.list(customerId, page, size, sort));
    }

    @PostMapping
    @PreAuthorize("hasAuthority('crm:contact:write')")
    public ResponseEntity<ApiResponse<ContactResponse>> create(
            @PathVariable long customerId, @Valid @RequestBody ContactRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        ContactCreateCommand command = new ContactCreateCommand(customerId, request);
        IdempotencyResult<ContactResponse> result = idempotency.execute(userId, "CRM_CONTACT_CREATE", key,
                command, ContactResponse.class, value -> value.id().toString(),
                () -> contacts.create(customerId, request));
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }
}
