package com.waka.operations.api;

import java.lang.reflect.Constructor;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.context.annotation.ClassPathScanningCandidateComponentProvider;
import org.springframework.core.type.filter.AnnotationTypeFilter;
import org.springframework.web.bind.annotation.RestController;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Spring must know how to build every controller: one constructor, or exactly one marked {@code @Autowired}.
 * A second constructor added for tests once stopped the whole server from starting; the database tests caught it,
 * this check catches it in the ordinary build.
 */
class ControllerWiringTest {
    @Test void everyControllerHasOneConstructorSpringCanUse() throws Exception {
        var scanner = new ClassPathScanningCandidateComponentProvider(false);
        scanner.addIncludeFilter(new AnnotationTypeFilter(RestController.class));
        var found = scanner.findCandidateComponents("com.waka");
        assertTrue(found.size() >= 20, "the controllers are found");
        List<String> ambiguous = new ArrayList<>();
        for (var candidate : found) {
            Class<?> type = Class.forName(candidate.getBeanClassName());
            Constructor<?>[] all = type.getDeclaredConstructors();
            long marked = Arrays.stream(all).filter(c -> c.isAnnotationPresent(Autowired.class)).count();
            if (all.length > 1 && marked != 1) ambiguous.add(type.getSimpleName());
        }
        assertEquals(List.of(), ambiguous, "controllers Spring cannot build");
    }
}
