package com.Rahul.AshaSathi.security;

import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;

/**
 * Resolves the identity of the caller from the Spring Security context.
 * The JWT filter stores the token subject (user email) as the principal.
 */
public final class CurrentUser {

    private CurrentUser() {
    }

    /**
     * @return the authenticated caller's email (JWT subject)
     * @throws IllegalStateException if there is no authenticated user
     */
    public static String email() {
        Authentication auth = SecurityContextHolder.getContext().getAuthentication();
        if (auth == null || auth.getName() == null || auth.getName().isBlank()) {
            throw new IllegalStateException("No authenticated user in security context");
        }
        return auth.getName();
    }
}
