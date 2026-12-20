package com.Rahul.AshaSathi.repository;

import com.Rahul.AshaSathi.entity.TaskCreationReceipt;
import org.springframework.data.jpa.repository.JpaRepository;

import java.util.List;
import java.util.Optional;

public interface TaskCreationReceiptRepository extends JpaRepository<TaskCreationReceipt, Long> {
    Optional<TaskCreationReceipt> findByUserIdAndClientRequestId(Long userId, String clientRequestId);
    List<TaskCreationReceipt> findByUserIdAndTaskIdIn(Long userId, List<Long> taskIds);
}
