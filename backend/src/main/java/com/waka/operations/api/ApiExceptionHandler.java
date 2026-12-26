package com.waka.operations.api;

import com.waka.identity.api.ProfileHttpException;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.ResponseEntity;
import org.springframework.web.ErrorResponse;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.context.request.ServletWebRequest;
import org.springframework.web.context.request.WebRequest;
import org.springframework.web.multipart.MaxUploadSizeExceededException;
import org.springframework.web.servlet.mvc.method.annotation.ResponseEntityExceptionHandler;

/** Les messages et proprietes des exceptions ne sont jamais serialises. */
@RestControllerAdvice
public final class ApiExceptionHandler extends ResponseEntityExceptionHandler {

    @Override
    protected ResponseEntity<Object> handleExceptionInternal(Exception exception, Object body,
            HttpHeaders headers, HttpStatusCode statusCode, WebRequest request) {
        ResponseEntity<SafeApiProblem> safe = safeResponse(statusCode.value(), headers,
                ((ServletWebRequest) request).getRequest());
        return new ResponseEntity<>(safe.getBody(), safe.getHeaders(), safe.getStatusCode());
    }

    /**
     * E6 (6 December 2026): a file over the multipart limits (10 MiB per file, 11 MiB per request) is refused by Spring
     * before any controller runs. On the media library route the refusal carries the library's own code, the same as a
     * file the route itself finds too large; elsewhere it stays the general one.
     */
    @Override
    protected ResponseEntity<Object> handleMaxUploadSizeExceededException(MaxUploadSizeExceededException exception,
            HttpHeaders headers, HttpStatusCode status, WebRequest request) {
        HttpServletRequest servlet = ((ServletWebRequest) request).getRequest();
        ResponseEntity<SafeApiProblem> safe = SafeApiProblem.response(413, servlet,
                MEDIA_LIBRARY.equals(servlet.getRequestURI()) ? "MEDIA_TOO_LARGE" : null);
        return new ResponseEntity<>(safe.getBody(), safe.getHeaders(), safe.getStatusCode());
    }
    private static final String MEDIA_LIBRARY = "/api/v1/admin/media";

    /** More specific than the inherited ErrorResponseException handler, which would drop the selected code. */
    @ExceptionHandler(ProfileHttpException.class)
    public ResponseEntity<SafeApiProblem> handleProfile(ProfileHttpException exception, HttpServletRequest request) {
        return withRetryAfter(SafeApiProblem.response(exception.getStatusCode().value(), request, exception.code()),
                exception.getHeaders());
    }

    /**
     * A 429 keeps its Retry-After (whole seconds, from the server's own limits, never from the request): the app tells the
     * person when to try again (simulation of 5 December 2026, E8). Any other value, or any other status, adds nothing.
     */
    private static ResponseEntity<SafeApiProblem> withRetryAfter(ResponseEntity<SafeApiProblem> safe, HttpHeaders original) {
        String retry = original == null ? null : original.getFirst(HttpHeaders.RETRY_AFTER);
        if (safe.getStatusCode().value() != 429 || retry == null || !retry.matches("[1-9][0-9]{0,6}")) return safe;
        HttpHeaders headers = new HttpHeaders();
        headers.putAll(safe.getHeaders());
        headers.set(HttpHeaders.RETRY_AFTER, retry);
        return new ResponseEntity<>(safe.getBody(), headers, safe.getStatusCode());
    }

    /** Founder, 21 December 2026: he put this service on hold; the app says so and offers what still works. */
    @ExceptionHandler(com.waka.controls.ServicePausedException.class)
    public ResponseEntity<SafeApiProblem> handlePaused(com.waka.controls.ServicePausedException paused, HttpServletRequest request) {
        return SafeApiProblem.response(409, request, "SERVICE_PAUSED");
    }

    /** Founder, 25 December 2026: an examiner's account asked for something real; its app only simulates it. */
    @ExceptionHandler(com.waka.controls.ExaminerAccountException.class)
    public ResponseEntity<SafeApiProblem> handleExaminer(com.waka.controls.ExaminerAccountException apart, HttpServletRequest request) {
        return SafeApiProblem.response(403, request, "EXAMINER_ACCOUNT");
    }

    @ExceptionHandler(Exception.class)
    public ResponseEntity<SafeApiProblem> handle(Exception exception, HttpServletRequest request) {
        int status = exception instanceof ErrorResponse error ? error.getStatusCode().value() : 500;
        return safeResponse(status, exception instanceof ErrorResponse error ? error.getHeaders() : HttpHeaders.EMPTY,
                request);
    }

    private ResponseEntity<SafeApiProblem> safeResponse(int status, HttpHeaders originalHeaders,
            HttpServletRequest request) {
        if (status < 400 || status > 599) {
            status = 500;
        }
        ResponseEntity<SafeApiProblem> safe = SafeApiProblem.response(status, request);
        if (status == 405) {
            HttpHeaders headers = new HttpHeaders();
            headers.putAll(safe.getHeaders());
            headers.setAllow(originalHeaders.getAllow());
            return new ResponseEntity<>(safe.getBody(), headers, safe.getStatusCode());
        }
        return withRetryAfter(safe, originalHeaders);
    }
}
