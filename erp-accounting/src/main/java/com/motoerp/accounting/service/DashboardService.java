package com.motoerp.accounting.service;

import com.motoerp.accounting.api.AccountingDtos.DashboardSummaryResponse;
import com.motoerp.accounting.mapper.PayableMapper;
import com.motoerp.accounting.mapper.ReceivableMapper;
import org.springframework.stereotype.Service;

@Service
public class DashboardService {

    private final ReceivableMapper receivables;
    private final PayableMapper payables;

    public DashboardService(ReceivableMapper receivables, PayableMapper payables) {
        this.receivables = receivables;
        this.payables = payables;
    }

    public DashboardSummaryResponse summary() {
        return new DashboardSummaryResponse(receivables.sumOriginalAmount(), payables.sumOriginalAmount(),
                receivables.sumBalance(), payables.sumBalance());
    }
}
