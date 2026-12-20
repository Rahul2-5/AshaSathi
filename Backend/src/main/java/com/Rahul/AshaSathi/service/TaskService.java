package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.dto.CreateTaskRequest;
import com.Rahul.AshaSathi.dto.TaskCreationResponse;
import com.Rahul.AshaSathi.dto.TaskResponse;
import com.Rahul.AshaSathi.entity.Task;
import com.Rahul.AshaSathi.entity.TaskCreationReceipt;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.TaskCreationReceiptRepository;
import com.Rahul.AshaSathi.repository.TaskRepository;
import com.Rahul.AshaSathi.repository.UserRepository;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.time.LocalDate;
import java.util.List;
import java.util.Map;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

@Service
@Transactional
public class TaskService {

    private static final Pattern KEY_FORMAT = Pattern.compile("[a-zA-Z0-9_-]{1,64}");
    private static final LocalDate FIRST_WIRE_DATE = LocalDate.of(1, 1, 1);

    private final TaskRepository taskRepo;
    private final TaskCreationReceiptRepository receiptRepo;
    private final UserRepository userRepo;
    private final TaskWorkday workday;

    public TaskService(TaskRepository taskRepo, TaskCreationReceiptRepository receiptRepo,
                       UserRepository userRepo, TaskWorkday workday) {
        this.taskRepo = taskRepo;
        this.receiptRepo = receiptRepo;
        this.userRepo = userRepo;
        this.workday = workday;
    }

    public TaskCreationResponse createTask(CreateTaskRequest request, User owner) {
        String key = request.clientRequestId();
        if (key == null) {
            // Retain legacy semantics: ignore an unversioned caller's date field.
            return TaskCreationResponse.existing(insertTask(request, owner, workday.today()), null);
        }
        if (!KEY_FORMAT.matcher(key).matches()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Invalid task creation request ID");
        }

        // Serialize receipt creation across processes sharing this database, then
        // commit the task and acknowledgment in the same transaction.
        User lockedOwner = userRepo.findForUpdateById(owner.getId())
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.UNAUTHORIZED));
        var prior = receiptRepo.findByUserIdAndClientRequestId(lockedOwner.getId(), key);
        if (prior.isPresent()) {
            Long taskId = prior.get().getTaskId();
            return taskRepo.findByIdAndUserId(taskId, lockedOwner.getId())
                    .map(task -> TaskCreationResponse.existing(task, key))
                    .orElseGet(() -> TaskCreationResponse.deleted(taskId, key));
        }

        LocalDate today = workday.today();
        LocalDate created = request.createdDate() != null ? request.createdDate() : today;
        if (created.isBefore(FIRST_WIRE_DATE) || created.isAfter(today)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Invalid task workday");
        }
        Task saved = insertTask(request, lockedOwner, created);
        receiptRepo.save(new TaskCreationReceipt(lockedOwner, key, saved.getId()));
        return TaskCreationResponse.existing(saved, key);
    }

    private Task insertTask(CreateTaskRequest request, User owner, LocalDate created) {
        Task task = new Task();
        task.setTitle(request.title());
        task.setDescription(request.description());
        task.setStatus(request.status());
        task.setUser(owner);
        task.setCreatedDate(created.toString());
        return taskRepo.save(task);
    }

    public record TodayTasks(LocalDate date, List<TaskResponse> tasks) {}

    @Transactional(readOnly = true)
    public TodayTasks getTodayTasks(Long userId) {
        LocalDate date = workday.today(); // Capture once so the header matches the query at midnight.
        var tasks = taskRepo.findByUserIdAndCreatedDate(userId, date.toString());
        var taskIds = tasks.stream().map(Task::getId).toList();
        // The key is an account-scoped display dedupe hint, not a mutation
        // acknowledgment. Only POST returns the canonical create receipt.
        Map<Long, String> keys = taskIds.isEmpty() ? Map.of()
                : receiptRepo.findByUserIdAndTaskIdIn(userId, taskIds).stream()
                    .collect(Collectors.toMap(TaskCreationReceipt::getTaskId, TaskCreationReceipt::getClientRequestId));
        var rows = tasks.stream()
                .map(task -> new TaskResponse(task.getId(), task.getTitle(), task.getDescription(),
                        task.getStatus(), task.getCreatedDate(), keys.get(task.getId())))
                .toList();
        return new TodayTasks(date, rows);
    }

    public Task updateTask(Long taskId, Task updatedTask, Long userId) {
        Task task = taskRepo.findByIdAndUserId(taskId, userId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Task not found"));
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
