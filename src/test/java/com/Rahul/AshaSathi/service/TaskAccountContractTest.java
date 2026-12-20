package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.controller.TaskController;
import com.Rahul.AshaSathi.dto.CreateTaskRequest;
import com.Rahul.AshaSathi.entity.Task;
import com.Rahul.AshaSathi.entity.TaskCreationReceipt;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.TaskCreationReceiptRepository;
import com.Rahul.AshaSathi.repository.TaskRepository;
import com.Rahul.AshaSathi.repository.UserRepository;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.server.ResponseStatusException;

import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;

class TaskAccountContractTest {
    private static final String KEY = "81a99f3c-a308-4a5b-87c9-c06758f5fa6a";
    private static final LocalDate TODAY = LocalDate.of(2027, 1, 2);
    private final TaskRepository tasks = mock(TaskRepository.class);
    private final TaskCreationReceiptRepository receipts = mock(TaskCreationReceiptRepository.class);
    private final UserRepository users = mock(UserRepository.class);
    private final TaskService service = taskServiceAt("2027-01-01T18:30:00Z");

    @AfterEach
    void clearAuthentication() {
        SecurityContextHolder.clearContext();
    }

    @Test
    void createsFreshLegacyTaskForSignedInOwnerOnCurrentWorkday() {
        var owner = authenticate();
        var controller = new TaskController(service, users);
        when(tasks.save(any(Task.class))).thenAnswer(call -> {
            Task saved = call.getArgument(0);
            assertNull(saved.getId());
            assertSame(owner, saved.getUser());
            saved.setId(10L);
            return saved;
        });

        var response = controller.createTask(request(null, TODAY.minusDays(1)));
        assertNotNull(response.getBody());
        assertEquals(10L, response.getBody().id());
        assertEquals("Fixture task", response.getBody().title());
        assertEquals(TODAY.toString(), response.getBody().createdDate());
        verify(tasks).save(any(Task.class));
        verifyNoInteractions(receipts);
    }

    @Test
    void usesSameIndiaWorkdayInHeaderAndQueryAcrossMidnightRegardlessOfClockZone() {
        var owner = authenticate();
        when(tasks.findByUserIdAndCreatedDate(eq(owner.getId()), anyString())).thenReturn(List.of());
        var before = new TaskController(taskServiceAt("2027-01-01T18:29:59Z"), users).getTodayTasks();
        var after = new TaskController(service, users).getTodayTasks();
        assertEquals("2027-01-01", before.getHeaders().getFirst(TaskController.WORKDAY_HEADER));
        assertEquals("2027-01-02", after.getHeaders().getFirst(TaskController.WORKDAY_HEADER));
        assertEquals(owner.getId().toString(), after.getHeaders().getFirst(TaskController.ACCOUNT_ID_HEADER));
        assertEquals("idempotent-v1", after.getHeaders().getFirst(TaskController.TASK_CONTRACT_HEADER));
        assertEquals(List.of(), after.getBody());
        verify(tasks).findByUserIdAndCreatedDate(owner.getId(), "2027-01-01");
        verify(tasks).findByUserIdAndCreatedDate(owner.getId(), "2027-01-02");
    }

    @Test
    void rosterTagsOnlyTheKeyedRowUsingReceiptsScopedToTheSignedInAccount() {
        var owner = authenticate();
        var keyed = new Task();
        keyed.setId(10L);
        var legacy = new Task();
        legacy.setId(11L);
        when(tasks.findByUserIdAndCreatedDate(owner.getId(), TODAY.toString())).thenReturn(List.of(keyed, legacy));
        when(receipts.findByUserIdAndTaskIdIn(owner.getId(), List.of(10L, 11L)))
                .thenReturn(List.of(new TaskCreationReceipt(owner, KEY, 10L)));
        var response = new TaskController(service, users).getTodayTasks();
        assertNotNull(response.getBody());
        assertEquals(KEY, response.getBody().getFirst().getClientRequestId());
        assertNull(response.getBody().get(1).getClientRequestId());
    }

    @Test
    void createsKeyedTaskAndKeepsOriginalOfflineDateAfterMidnight() {
        var owner = authenticate();
        when(users.findForUpdateById(owner.getId())).thenReturn(Optional.of(owner));
        when(receipts.findByUserIdAndClientRequestId(owner.getId(), KEY)).thenReturn(Optional.empty());
        when(tasks.save(any(Task.class))).thenAnswer(call -> {
            Task saved = call.getArgument(0);
            saved.setId(10L);
            return saved;
        });
        var response = new TaskController(service, users).createTask(request(KEY, TODAY.minusDays(1)));
        assertEquals(HttpStatus.OK, response.getStatusCode());
        assertEquals("idempotent-v1", response.getHeaders().getFirst(TaskController.TASK_CONTRACT_HEADER));
        assertNotNull(response.getBody());
        assertEquals(KEY, response.getBody().clientRequestId());
        assertEquals(TODAY.minusDays(1).toString(), response.getBody().createdDate());
        var operations = inOrder(users, receipts, tasks);
        operations.verify(users).findForUpdateById(owner.getId());
        operations.verify(receipts).findByUserIdAndClientRequestId(owner.getId(), KEY);
        operations.verify(tasks).save(any(Task.class));
        operations.verify(receipts).save(any(TaskCreationReceipt.class));
    }

    @Test
    void duplicateReplayReturnsNewerServerFieldsWithoutSaving() {
        var owner = authenticate();
        when(users.findForUpdateById(owner.getId())).thenReturn(Optional.of(owner));
        when(receipts.findByUserIdAndClientRequestId(owner.getId(), KEY))
                .thenReturn(Optional.of(new TaskCreationReceipt(owner, KEY, 10L)));
        var current = new Task();
        current.setId(10L);
        current.setTitle("Newer title");
        current.setStatus("COMPLETED");
        current.setCreatedDate(TODAY.minusDays(1).toString());
        when(tasks.findByIdAndUserId(10L, owner.getId())).thenReturn(Optional.of(current));
        var response = new TaskController(service, users).createTask(request(KEY, TODAY));
        assertEquals(HttpStatus.OK, response.getStatusCode());
        assertNotNull(response.getBody());
        assertEquals(10L, response.getBody().id());
        assertEquals("Newer title", response.getBody().title());
        assertEquals("COMPLETED", response.getBody().status());
        assertEquals(KEY, response.getBody().clientRequestId());
        verify(tasks, never()).save(any());
        verify(receipts, never()).save(any());
    }

    @Test
    void deletedReplayGetsGoneWithTaskIdAndSameKeyWithoutAnotherInsert() {
        var owner = authenticate();
        when(users.findForUpdateById(owner.getId())).thenReturn(Optional.of(owner));
        when(receipts.findByUserIdAndClientRequestId(owner.getId(), KEY))
                .thenReturn(Optional.of(new TaskCreationReceipt(owner, KEY, 10L)));
        when(tasks.findByIdAndUserId(10L, owner.getId())).thenReturn(Optional.empty());
        var response = new TaskController(service, users).createTask(request(KEY, TODAY));
        assertEquals(HttpStatus.GONE, response.getStatusCode());
        assertNotNull(response.getBody());
        assertEquals(10L, response.getBody().id());
        assertEquals(KEY, response.getBody().clientRequestId());
        assertTrue(response.getBody().deleted());
        assertNull(response.getBody().description());
        verify(tasks, never()).save(any());
    }

    @Test
    void rejectsFutureWorkdayForNewKeyWithoutInserting() {
        var owner = authenticate();
        when(users.findForUpdateById(owner.getId())).thenReturn(Optional.of(owner));
        var exception = assertThrows(ResponseStatusException.class,
                () -> service.createTask(request(KEY, TODAY.plusDays(1)), owner));
        assertEquals(HttpStatus.BAD_REQUEST, exception.getStatusCode());
        verify(tasks, never()).save(any());
    }

    private static CreateTaskRequest request(String key, LocalDate date) {
        return new CreateTaskRequest("Fixture task", "Fixture notes", "PENDING", key, date);
    }

    private TaskService taskServiceAt(String instant) {
        return new TaskService(tasks, receipts, users,
                new TaskWorkday(Clock.fixed(Instant.parse(instant), ZoneId.of("Pacific/Honolulu"))));
    }

    private User authenticate() {
        var owner = new User();
        owner.setId(3L);
        owner.setEmail("fixture-owner@example.invalid");
        SecurityContextHolder.getContext().setAuthentication(
                UsernamePasswordAuthenticationToken.authenticated(owner.getEmail(), "", List.of()));
        when(users.findByEmail(owner.getEmail())).thenReturn(Optional.of(owner));
        return owner;
    }
}
