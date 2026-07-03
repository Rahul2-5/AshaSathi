package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.dto.PatientRequest;
import com.Rahul.AshaSathi.entity.Patient;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.PatientRepository;
import jakarta.persistence.EntityManager;
import jakarta.persistence.PersistenceContext;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.io.File;

@Service
@Transactional
public class PatientService {

    private final PatientRepository patientRepository;

    @PersistenceContext
    private EntityManager entityManager;

    public PatientService(PatientRepository patientRepository) {
        this.patientRepository = patientRepository;
    }

    public Patient savePatient(PatientRequest request, User user) {
        // If clientTempId is provided and a patient with that clientTempId exists,
        // return the existing patient (avoid duplicate creates from offline retries).
        if (request.getClientTempId() != null && !request.getClientTempId().isEmpty()) {
            Patient existing = patientRepository
                    .findByClientTempIdAndUserId(request.getClientTempId(), user.getId())
                    .orElse(null);
            if (existing != null) {
                existing.setPatientName(request.getPatientName());
                existing.setAge(request.getAge());
                existing.setDateOfBirth(request.getDateOfBirth());
                existing.setGender(request.getGender());
                existing.setCaste(request.getCaste());
                existing.setIsPregnant(request.getIsPregnant());
                existing.setMonthsOfPregnancy(request.getMonthsOfPregnancy());
                existing.setExpectedDeliveryDate(request.getExpectedDeliveryDate());
                existing.setDeclinedHealthInfo(request.getDeclinedHealthInfo());
                if (request.getDiseases() != null) existing.setDiseases(request.getDiseases());
                existing.setAddress(request.getAddress());
                existing.setDescription(request.getDescription());
                existing.setPhoneNumber(request.getPhoneNumber());
                if (request.getPhotoPath() != null) existing.setPhotoPath(request.getPhotoPath());
                if (request.getMedicalConditions() != null) existing.setMedicalConditions(request.getMedicalConditions());
                return patientRepository.save(existing);
            }
        }

        Patient patient = new Patient();

        patient.setPatientName(request.getPatientName());
        patient.setAge(request.getAge());
        patient.setDateOfBirth(request.getDateOfBirth());
        patient.setGender(request.getGender());
        patient.setCaste(request.getCaste());
        patient.setIsPregnant(request.getIsPregnant());
        patient.setMonthsOfPregnancy(request.getMonthsOfPregnancy());
        patient.setExpectedDeliveryDate(request.getExpectedDeliveryDate());
        patient.setDeclinedHealthInfo(request.getDeclinedHealthInfo());
        patient.setDiseases(request.getDiseases());
        patient.setAddress(request.getAddress());
        patient.setDescription(request.getDescription());
        patient.setPhoneNumber(request.getPhoneNumber());
        if (request.getPhotoPath() != null) patient.setPhotoPath(request.getPhotoPath());
        if (request.getClientTempId() != null) patient.setClientTempId(request.getClientTempId());
        if (request.getMedicalConditions() != null) patient.setMedicalConditions(request.getMedicalConditions());
        patient.setUser(user);

        return patientRepository.save(patient);
    }

    public void deletePatient(Long id, Long userId) {
        Patient patient = patientRepository.findByIdAndUserId(id, userId)
                .orElseThrow(() -> new RuntimeException("Patient not found"));

        // Legacy schema compatibility: clear dependent disease rows first if table exists.
        try {
            entityManager.createNativeQuery("DELETE FROM patient_disease WHERE patient_id = :patientId")
                    .setParameter("patientId", id)
                    .executeUpdate();
        } catch (Exception ignored) {
            // No-op: table may not exist in newer schema versions.
        }

        deletePatientFiles(id, patient.getPhotoPath());
        patientRepository.delete(patient);
    }

    private void deletePatientFiles(Long id, String photoPath) {
        if (photoPath == null) return;

        File folder = new File("uploads/patients/" + id);
        if (folder.exists()) {
            File[] files = folder.listFiles();
            if (files != null) {
                for (File file : files) {
                    file.delete();
                }
            }
            folder.delete();
        }
    }

    @Transactional
    public Patient updatePatient(Long id, PatientRequest request, Long userId) {
        Patient patient = patientRepository.findByIdAndUserId(id, userId)
                .orElseThrow(() -> new RuntimeException("Patient not found"));

        patient.setPatientName(request.getPatientName());
        patient.setAge(request.getAge());
        patient.setDateOfBirth(request.getDateOfBirth());
        patient.setGender(request.getGender());
        patient.setCaste(request.getCaste());
        patient.setIsPregnant(request.getIsPregnant());
        patient.setMonthsOfPregnancy(request.getMonthsOfPregnancy());
        patient.setExpectedDeliveryDate(request.getExpectedDeliveryDate());
        patient.setDeclinedHealthInfo(request.getDeclinedHealthInfo());
        if (request.getDiseases() != null) patient.setDiseases(request.getDiseases());
        patient.setAddress(request.getAddress());
        patient.setDescription(request.getDescription());
        patient.setPhoneNumber(request.getPhoneNumber());
        if (request.getMedicalConditions() != null) patient.setMedicalConditions(request.getMedicalConditions());

        return patientRepository.save(patient);
    }
}
