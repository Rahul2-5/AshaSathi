package com.Rahul.AshaSathi.entity;

import jakarta.persistence.*;
import lombok.Getter;
import lombok.NoArgsConstructor;
import org.hibernate.annotations.OnDelete;
import org.hibernate.annotations.OnDeleteAction;

/** Minimal durable create acknowledgment; no title, notes, or other task content. */
@Entity
@Getter
@NoArgsConstructor
@Table(name = "task_creation_receipts", uniqueConstraints = {
        @UniqueConstraint(name = "uk_task_create_owner_request", columnNames = {"user_id", "client_request_id"}),
        @UniqueConstraint(name = "uk_task_create_task_id", columnNames = "task_id")
})
public class TaskCreationReceipt {
    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @ManyToOne(fetch = FetchType.LAZY, optional = false)
    @JoinColumn(name = "user_id", nullable = false)
    @OnDelete(action = OnDeleteAction.CASCADE)
    private User user;

    @Column(name = "client_request_id", length = 64, nullable = false)
    private String clientRequestId;

    // Intentionally not a task foreign key: keep the acknowledgment after DELETE.
    @Column(name = "task_id", nullable = false)
    private Long taskId;

    public TaskCreationReceipt(User user, String clientRequestId, Long taskId) {
        this.user = user;
        this.clientRequestId = clientRequestId;
        this.taskId = taskId;
    }
}
