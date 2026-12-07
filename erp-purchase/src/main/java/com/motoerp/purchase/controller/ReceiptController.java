package com.motoerp.purchase.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.purchase.api.ReceiptDtos.ReceiptResponse;
import com.motoerp.purchase.service.ReceiptService;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@Validated
@RestController
@RequestMapping("/receipts")
@PreAuthorize("hasAuthority('purchase:order:read')")
public class ReceiptController {

    private final ReceiptService receipts;
    private final ApiResponses responses;

    public ReceiptController(ReceiptService receipts, ApiResponses responses) {
        this.receipts = receipts;
        this.responses = responses;
    }

    @GetMapping("/{id}")
    public ResponseEntity<ApiResponse<ReceiptResponse>> get(@PathVariable long id) {
        return responses.ok(receipts.get(id));
    }
}
