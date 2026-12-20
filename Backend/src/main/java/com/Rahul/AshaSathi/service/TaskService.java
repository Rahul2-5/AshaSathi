package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.dto.CreateTaskRequest;
import com.Rahul.AshaSathi.dto.TaskResponse;
import com.Rahul.AshaSathi.entity.Task;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.TaskRepository;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDate;
import java.util.List;

@Service
@Transactional
public class TaskService {

    private final TaskRepository taskRepo;

    public TaskService(TaskRepository taskRepo) {
        this.taskRepo = taskRepo;
    }

    public Task createTask(CreateTaskRequest request, User owner) {
        Task task = new Task();
        task.setTitle(request.title());
        task.setDescription(request.description());
        task.setStatus(request.status());
        task.setUser(owner);
        task.setCreatedDate(LocalDate.now().toString());
        return taskRepo.save(task);
    }

    @Transactional(readOnly = true)
    public List<TaskResponse> getTodayTasks(Long userId) {
        return taskRepo.findByUserIdAndCreatedDate(
                        userId,
                        LocalDate.now().toString()
                ).stream()
                .map(task -> new TaskResponse(
                        task.getId(),
                        task.getTitle(),
                        task.getDescription(),
                        task.getStatus(),
                        task.getCreatedDate()
                ))
                .toList();
    }

    public Task updateTask(Long taskId, Task updatedTask, Long userId) {
        Task task = taskRepo.findById(taskId)
                .orElseThrow(() -> new RuntimeException("Task not found"));

        if (!task.getUser().getId().equals(userId)) {
            throw new RuntimeException("Unauthorized: Task does not belong to this user");
        }

        if (updatedTask.getTitle() != null) {
            task.setTitle(updatedTask.getTitle());
        }
        if (updatedTask.getDescription() != null) {
            task.setDescription(updatedTask.getDescription());
        }
        if (updatedTask.getStatus() != null) {
            task.setStatus(updatedTask.getStatus());
        }

        return taskRepo.save(task);
    }

    public void deleteTask(Long taskId, Long userId) {
        taskRepo.deleteByIdAndUserId(taskId, userId);
    }
}
