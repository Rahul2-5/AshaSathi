package com.Rahul.AshaSathi.service;

import org.springframework.stereotype.Component;

import java.time.Clock;
import java.time.LocalDate;
import java.time.ZoneId;

/** Shared field-work day; does not depend on the dyno's or database's host timezone. */
@Component
public class TaskWorkday {
    private static final ZoneId FIELD_ZONE = ZoneId.of("Asia/Kolkata");
    private final Clock clock;

    public TaskWorkday() {
        this(Clock.systemUTC());
    }

    TaskWorkday(Clock clock) {
        this.clock = clock;
    }

    LocalDate today() {
        return LocalDate.now(clock.withZone(FIELD_ZONE));
    }
}
