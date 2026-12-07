package com.motoerp.accounting.controller;

import com.motoerp.accounting.api.AccountingDtos.DashboardSummaryResponse;
import com.motoerp.accounting.service.DashboardService;
import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.web.ApiResponses;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/dashboard")
@PreAuthorize("hasAuthority('dashboard:read')")
public class DashboardController {

    private final DashboardService dashboard;
    private final ApiResponses responses;

    public DashboardController(DashboardService dashboard, ApiResponses responses) {
        this.dashboard = dashboard;
        this.responses = responses;
    }

    @GetMapping("/summary")
    public ResponseEntity<ApiResponse<DashboardSummaryResponse>> summary() {
        return responses.ok(dashboard.summary());
    }
}
