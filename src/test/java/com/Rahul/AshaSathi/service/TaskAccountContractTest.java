package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.controller.TaskController;
import com.Rahul.AshaSathi.dto.CreateTaskRequest;
import com.Rahul.AshaSathi.entity.Task;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.TaskRepository;
import com.Rahul.AshaSathi.repository.UserRepository;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;

import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;

class TaskAccountContractTest {
    private final TaskRepository tasks = mock(TaskRepository.class);
    private final UserRepository users = mock(UserRepository.class);
    private final TaskService service = new TaskService(tasks);

    @AfterEach
    void clearAuthentication() {
        SecurityContextHolder.clearContext();
    }

    @Test
    void createAlwaysHandsPersistenceAFreshTaskAssignedToTheSignedInOwner() {
        var owner = authenticate();
        var controller = new TaskController(service, users);
        when(tasks.save(any(Task.class))).thenAnswer(call -> {
            Task saved = call.getArgument(0);
            assertNull(saved.getId());
            assertSame(owner, saved.getUser());
            saved.setId(10L);
            return saved;
        });

        var response = controller.createTask(new CreateTaskRequest("Fixture task", "Fixture notes", "PENDING"));
        assertNotNull(response.getBody());
        assertEquals(10L, response.getBody().getId());
        assertEquals("Fixture task", response.getBody().getTitle());
        verify(tasks).save(any(Task.class));
    }

    @Test
    void todayResponseIncludesServerVerifiedAccountIdAndKeepsItsListBody() {
        var owner = authenticate();
        var controller = new TaskController(service, users);
        when(tasks.findByUserIdAndCreatedDate(eq(owner.getId()), anyString())).thenReturn(List.of());
        var response = controller.getTodayTasks();
        assertEquals(owner.getId().toString(), response.getHeaders().getFirst(TaskController.ACCOUNT_ID_HEADER));
        assertEquals(List.of(), response.getBody());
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
