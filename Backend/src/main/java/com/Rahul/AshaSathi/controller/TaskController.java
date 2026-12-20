package com.Rahul.AshaSathi.controller;

import com.Rahul.AshaSathi.dto.CreateTaskRequest;
import com.Rahul.AshaSathi.dto.TaskResponse;
import com.Rahul.AshaSathi.entity.Task;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.UserRepository;
import com.Rahul.AshaSathi.service.TaskService;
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

    private final TaskService taskService;
    private final UserRepository userRepository;

    public TaskController(TaskService taskService, UserRepository userRepository) {
        this.taskService = taskService;
        this.userRepository = userRepository;
    }

    @PostMapping
    public ResponseEntity<Task> createTask(@RequestBody CreateTaskRequest request) {
        User user = getCurrentUser();
        return ResponseEntity.ok(taskService.createTask(request, user));
    }

    @GetMapping("/today")
    public ResponseEntity<List<TaskResponse>> getTodayTasks() {
        User user = getCurrentUser();
        return ResponseEntity.ok()
                .header(ACCOUNT_ID_HEADER, user.getId().toString())
                .body(taskService.getTodayTasks(user.getId()));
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
