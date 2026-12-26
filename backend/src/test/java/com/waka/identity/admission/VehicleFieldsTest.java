package com.waka.identity.admission;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import org.junit.jupiter.api.Test;

/** K97: a file already sent is completed, never changed; the seats only come down to what the car's paper allows. */
class VehicleFieldsTest {
    private static VehicleFields car(Integer total, Integer seats) {
        return new VehicleFields("Toyota", "Corolla", null, "Grise", "CE 3187 TX", total, seats, null);
    }

    @Test void theSeatsComeDownWithTheCapacityWrittenAfterwards() {
        assertTrue(car(null, 4).completedBy(car(5, 4)));
        assertTrue(car(null, 4).completedBy(car(4, 3)), "four people with the driver: three passengers");
        assertTrue(car(null, 5).completedBy(car(5, 4)));
    }

    @Test void nothingElseMovesOnceTheFileIsSent() {
        assertFalse(car(null, 4).completedBy(car(null, 3)), "no capacity, no reason");
        assertFalse(car(null, 4).completedBy(car(5, 3)), "four were allowed");
        assertFalse(car(null, 4).completedBy(car(4, 2)), "lower than needed");
        assertFalse(car(null, 3).completedBy(car(5, 4)), "never more seats");
        assertFalse(car(5, 4).completedBy(car(4, 3)), "the capacity was already written");
    }
}
