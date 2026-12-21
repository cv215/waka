package com.waka.controls;

/** The founder put this service on hold: nothing new begins (409 SERVICE_PAUSED); what is under way is never touched. */
public final class ServicePausedException extends RuntimeException {
    private final AppService service;
    public ServicePausedException(AppService service) { super(service.name(), null, false, false); this.service = service; }
    public AppService service() { return service; }
}
