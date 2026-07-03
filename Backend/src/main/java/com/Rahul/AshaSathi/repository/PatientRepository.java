package com.Rahul.AshaSathi.repository;

import com.Rahul.AshaSathi.entity.Patient;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.stereotype.Repository;

import java.util.List;
import java.util.Optional;

@Repository
public interface PatientRepository extends JpaRepository<Patient, Long> {
    List<Patient> findTop5ByUserIdOrderByUpdatedAtDesc(Long userId);
    List<Patient> findByUserId(Long userId);
    Optional<Patient> findByIdAndUserId(Long id, Long userId);
    Optional<Patient> findByClientTempIdAndUserId(String clientTempId, Long userId);
    long deleteByClientTempIdStartingWith(String clientTempIdPrefix);
}
