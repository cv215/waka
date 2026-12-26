package com.waka.controls;

/** An examiner's account asked for something real (403 EXAMINER_ACCOUNT): nothing was read for it nor written. */
public final class ExaminerAccountException extends RuntimeException {
    public ExaminerAccountException() { super("EXAMINER_ACCOUNT", null, false, false); }
}
