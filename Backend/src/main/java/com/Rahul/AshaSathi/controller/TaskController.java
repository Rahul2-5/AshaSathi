package com.Rahul.AshaSathi.controller;

import com.Rahul.AshaSathi.dto.CreateTaskRequest;
import com.Rahul.AshaSathi.dto.TaskCreationResponse;
import com.Rahul.AshaSathi.dto.TaskResponse;
import com.Rahul.AshaSathi.entity.Task;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.UserRepository;
import com.Rahul.AshaSathi.service.TaskService;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequestMapping("/api/tasks")
@PreAuthorize("isAuthenticated()")
public class TaskController {

    public static final String ACCOUNT_ID_HEADER = "X-AshaSathi-Account-Id";
    public static final String TASK_CONTRACT_HEADER = "X-AshaSathi-Task-Contract";
    public static final String WORKDAY_HEADER = "X-AshaSathi-Workday";
    private static final String TASK_CONTRACT = "idempotent-v1";

    private final TaskService taskService;
    private final UserRepository userRepository;

    public TaskController(TaskService taskService, UserRepository userRepository) {
        this.taskService = taskService;
        this.userRepository = userRepository;
    }

    @PostMapping
    public ResponseEntity<TaskCreationResponse> createTask(@RequestBody CreateTaskRequest request) {
        User user = getCurrentUser();
        var result = taskService.createTask(request, user);
        return ResponseEntity.status(Boolean.TRUE.equals(result.deleted()) ? HttpStatus.GONE : HttpStatus.OK)
                .header(ACCOUNT_ID_HEADER, user.getId().toString())
                .header(TASK_CONTRACT_HEADER, TASK_CONTRACT)
                .body(result);
    }

    @GetMapping("/today")
    public ResponseEntity<List<TaskResponse>> getTodayTasks() {
        User user = getCurrentUser();
        var today = taskService.getTodayTasks(user.getId());
        return ResponseEntity.ok()
                .header(ACCOUNT_ID_HEADER, user.getId().toString())
                .header(TASK_CONTRACT_HEADER, TASK_CONTRACT)
                .header(WORKDAY_HEADER, today.date().toString())
                .body(today.tasks());
    }

    @PutMapping("/{taskId}")
    public ResponseEntity<Task> updateTask(@PathVariable Long taskId, @RequestBody Task updatedTask) {
        User user = getCurrentUser();
        return ResponseEntity.ok(taskService.updateTask(taskId, updatedTask, user.getId()));
    }

    @DeleteMapping("/{taskId}")
    public ResponseEntity<Void> deleteTask(@PathVariable Long taskId) {
        User user = getCurrentUser();
        taskService.deleteTask(taskId, user.getId());
        return ResponseEntity.noContent().build();
    }

    private User getCurrentUser() {
        Authentication auth =
                SecurityContextHolder.getContext().getAuthentication();

        if (auth == null || auth.getPrincipal() == null) {
            throw new RuntimeException("Unauthenticated request");
        }

        String email = auth.getPrincipal().toString();
        return userRepository.findByEmail(email)
                .orElseThrow(() -> new RuntimeException("User not found"));
    }
}
