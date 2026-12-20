package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.entity.Patient;
import com.Rahul.AshaSathi.repository.PatientRepository;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.core.io.Resource;
import org.springframework.core.io.UrlResource;
import org.springframework.web.multipart.MultipartFile;

import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.net.MalformedURLException;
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

    @Transactional
    public void uploadPatientPhoto(
            Long patientId,
            MultipartFile file,
            Long userId
    ) throws IOException {

        Patient patient = patientRepository.findForUpdateByIdAndUserId(patientId, userId)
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

    public Resource loadPatientPhoto(Long patientId, Long userId)
            throws IOException {
        patientRepository.findByIdAndUserId(patientId, userId)
                .orElseThrow(() -> new RuntimeException("Patient not found"));

        Path uploadRoot = Paths.get(UPLOAD_DIR).toAbsolutePath().normalize();
        Path photoPath = uploadRoot
                .resolve(patientId.toString())
                .resolve("profile.jpg")
                .normalize();
        if (!photoPath.startsWith(uploadRoot)) {
            throw new FileNotFoundException("Photo not found");
        }

        try {
            Resource resource = new UrlResource(photoPath.toUri());
            if (!resource.exists() || !resource.isReadable()) {
                throw new FileNotFoundException("Photo not found");
            }
            return resource;
        } catch (MalformedURLException e) {
            throw new FileNotFoundException("Photo not found");
        }
    }
}
