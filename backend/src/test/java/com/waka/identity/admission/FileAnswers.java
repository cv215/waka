package com.waka.identity.admission;

import java.util.List;

/** For the tests about something else: a file sent with « pas maintenant » about each of the essentials it lacks (K94). */
public final class FileAnswers {
    public static final List<PersistentDriverApplicationService.Declaration> NOT_NOW = DriverFileSteps.DEFAULT.stream()
            .map(item -> new PersistentDriverApplicationService.Declaration(item, "unable")).toList();
    private FileAnswers() { }
}
