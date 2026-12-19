package com.Rahul.AshaSathi.repository;

import com.Rahul.AshaSathi.entity.MedicalDocument;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import org.springframework.stereotype.Repository;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;
import java.util.Optional;

@Repository
public interface MedicalDocumentRepository extends JpaRepository<MedicalDocument, Long> {
    // Rows with no known owner stay intact but are not exposed to callers.
    @Query("SELECT d FROM MedicalDocument d WHERE d.id = :id AND d.ownerEmail = :owner")
    Optional<MedicalDocument> findByIdOwned(@Param("id") Long id, @Param("owner") String owner);

    @Query("SELECT d FROM MedicalDocument d WHERE d.ownerEmail = :owner ORDER BY d.createdAt DESC, d.id DESC")
    List<MedicalDocument> findAllOwned(@Param("owner") String owner);

    @Query("SELECT d FROM MedicalDocument d WHERE d.patientId = :patientId AND d.ownerEmail = :owner ORDER BY d.createdAt DESC, d.id DESC")
    List<MedicalDocument> findByPatientIdOwned(@Param("patientId") Long patientId, @Param("owner") String owner);

    @Modifying
    @Transactional
    @Query("UPDATE MedicalDocument d SET d.aiSummary = :aiSummary, d.ashaActions = :ashaActions WHERE d.id = :id")
    void updateSummary(@Param("id") Long id,
                       @Param("aiSummary") String aiSummary,
                       @Param("ashaActions") String ashaActions);
}
