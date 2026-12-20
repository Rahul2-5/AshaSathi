package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.controller.PatientController;
import com.Rahul.AshaSathi.dto.PatientRequest;
import com.Rahul.AshaSathi.entity.Patient;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.PatientRepository;
import com.Rahul.AshaSathi.repository.UserRepository;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.server.ResponseStatusException;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;

class PatientWriteSafetyTest {
    private final PatientRepository patients = mock(PatientRepository.class);
    private final UserRepository users = mock(UserRepository.class);
    private final PatientService service = new PatientService(patients, users);
    private final User owner = fakeOwner();
    private static final LocalDateTime VERSION = LocalDateTime.of(2026, 12, 2, 10, 2, 3, 456789000);

    @AfterEach
    void clearAuthentication() {
        SecurityContextHolder.clearContext();
    }

    @Test
    void retryReturnsExistingWithoutApplyingOldFieldsAndLocksBeforeChecking() {
        var current = patient();
        when(users.findForUpdateById(3L)).thenReturn(Optional.of(owner));
        when(patients.findAllByClientTempIdAndUserId("synthetic-request", 3L)).thenReturn(List.of(current));
        var replay = request("Outdated fixture name", null);
        replay.setClientTempId("synthetic-request");

        assertSame(current, service.savePatient(replay, owner));
        assertEquals("Current fixture name", current.getPatientName());
        var operations = inOrder(users, patients);
        operations.verify(users).findForUpdateById(3L);
        operations.verify(patients).findAllByClientTempIdAndUserId("synthetic-request", 3L);
        verify(patients, never()).saveAndFlush(any());
    }

    @Test
    void newClientKeyCanBeSavedForTheSignedInOwner() {
        when(users.findForUpdateById(3L)).thenReturn(Optional.of(owner));
        when(patients.findAllByClientTempIdAndUserId("synthetic-request", 3L)).thenReturn(List.of());
        when(patients.saveAndFlush(any(Patient.class))).thenAnswer(call -> call.getArgument(0));
        var input = request("New fixture name", null);
        input.setClientTempId("synthetic-request");

        var saved = service.savePatient(input, owner);
        assertEquals("synthetic-request", saved.getClientTempId());
        assertSame(owner, saved.getUser());
    }

    @Test
    void ambiguousLegacyKeysAreNotRewrittenOrSilentlySelected() {
        when(users.findForUpdateById(3L)).thenReturn(Optional.of(owner));
        when(patients.findAllByClientTempIdAndUserId("synthetic-request", 3L))
                .thenReturn(List.of(patient(), patient()));
        var replay = request("New fixture name", null);
        replay.setClientTempId("synthetic-request");

        var conflict = assertThrows(ResponseStatusException.class, () -> service.savePatient(replay, owner));
        assertEquals(HttpStatus.CONFLICT, conflict.getStatusCode());
        verify(patients, never()).saveAndFlush(any());
    }

    @Test
    void staleUpdateReturnsCurrentOwnedSnapshotWithoutSaving() {
        var current = patient();
        when(patients.findForUpdateByIdAndUserId(7L, 3L)).thenReturn(Optional.of(current));
        when(users.findByEmail(owner.getEmail())).thenReturn(Optional.of(owner));
        SecurityContextHolder.getContext().setAuthentication(
                UsernamePasswordAuthenticationToken.authenticated(owner.getEmail(), "", List.of()));
        var controller = new PatientController(service, patients, users);

        var response = controller.updatePatient(7L, request("Older local edit", VERSION.minusNanos(1000)));
        assertEquals(HttpStatus.CONFLICT, response.getStatusCode());
        assertEquals("1", response.getHeaders().getFirst(PatientController.WRITE_VERSION_HEADER));
        assertSame(current, response.getBody());
        assertEquals("Current fixture name", current.getPatientName());
        verify(patients, never()).saveAndFlush(any());
    }

    @Test
    void updatingWithoutAReadVersionFailsClosed() {
        var current = patient();
        when(patients.findForUpdateByIdAndUserId(7L, 3L)).thenReturn(Optional.of(current));
        var rejected = assertThrows(ResponseStatusException.class,
                () -> service.updatePatient(7L, request("Offline edit", null), 3L));
        assertEquals(HttpStatus.PRECONDITION_REQUIRED, rejected.getStatusCode());
        assertEquals("Current fixture name", current.getPatientName());
        verify(patients, never()).saveAndFlush(any());
    }

    @Test
    void exactReadVersionCanBeUpdated() {
        var current = patient();
        when(patients.findForUpdateByIdAndUserId(7L, 3L)).thenReturn(Optional.of(current));
        when(patients.saveAndFlush(current)).thenReturn(current);
        var saved = service.updatePatient(7L, request("New fixture name", VERSION), 3L);
        assertEquals("New fixture name", saved.getPatientName());
        verify(patients).saveAndFlush(current);
    }

    private static User fakeOwner() {
        User user = new User();
        user.setId(3L);
        user.setEmail("fixture-owner@example.invalid");
        return user;
    }

    private static Patient patient() {
        var patient = new Patient();
        patient.setId(7L);
        patient.setPatientName("Current fixture name");
        patient.setUpdatedAt(VERSION);
        return patient;
    }

    private static PatientRequest request(String name, LocalDateTime version) {
        var request = new PatientRequest();
        request.setPatientName(name);
        request.setExpectedUpdatedAt(version);
        return request;
    }
}
