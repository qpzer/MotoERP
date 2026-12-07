package com.motoerp.sales.api;

import jakarta.validation.constraints.NotNull;

public final class DemoDtos {

    private DemoDtos() {
    }

    public record DemoFaultRequest(@NotNull Boolean enabled) {
    }

    public record DemoFaultResponse(boolean enabled) {
    }
}
