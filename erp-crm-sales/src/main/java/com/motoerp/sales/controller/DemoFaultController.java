package com.motoerp.sales.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.sales.api.DemoDtos.DemoFaultRequest;
import com.motoerp.sales.api.DemoDtos.DemoFaultResponse;
import com.motoerp.sales.service.DemoFaultService;
import jakarta.validation.Valid;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/demo/at-failure")
@PreAuthorize("hasAuthority('demo:fault:write')")
public class DemoFaultController {

    private final DemoFaultService faults;
    private final ApiResponses responses;

    public DemoFaultController(DemoFaultService faults, ApiResponses responses) {
        this.faults = faults;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<DemoFaultResponse>> get() {
        return responses.ok(new DemoFaultResponse(faults.enabled()));
    }

    @PostMapping
    public ResponseEntity<ApiResponse<DemoFaultResponse>> set(@Valid @RequestBody DemoFaultRequest request) {
        return responses.ok(new DemoFaultResponse(faults.set(request.enabled())));
    }
}
