package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.entity.Patient;
import com.Rahul.AshaSathi.repository.PatientRepository;
import org.springframework.stereotype.Service;
import org.springframework.web.multipart.MultipartFile;

import java.io.File;
import java.io.IOException;
import java.nio.file.Path;
import java.nio.file.Paths;

@Service
public class PatientPhotoService {

    private final PatientRepository patientRepository;

    private static final String UPLOAD_DIR =
            System.getProperty("user.dir") + "/uploads/patients/";

    public PatientPhotoService(PatientRepository patientRepository) {
        this.patientRepository = patientRepository;
    }

    public void uploadPatientPhoto(
            Long patientId,
            MultipartFile file,
            Long userId
    ) throws IOException {

        Patient patient = patientRepository.findByIdAndUserId(patientId, userId)
                .orElseThrow(() -> new RuntimeException("Patient not found"));

        Path patientDir = Paths.get(UPLOAD_DIR, patientId.toString());
        File dir = patientDir.toFile();
        if (!dir.exists() && !dir.mkdirs()) {
            throw new IOException("Failed to create upload directory");
        }

        // Fixed filename ("profile.jpg") — no user-controlled filename is ever
        // written to disk, so there is no path-traversal surface here.
        Path filePath = patientDir.resolve("profile.jpg");
        file.transferTo(filePath.toFile());

        patient.setPhotoPath("/uploads/patients/" + patientId + "/profile.jpg");
        patientRepository.save(patient);
    }
}
