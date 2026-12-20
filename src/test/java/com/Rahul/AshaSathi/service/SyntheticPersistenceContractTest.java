
package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.dto.PatientRequest;
import com.Rahul.AshaSathi.entity.Family;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.FamilyRepository;
import com.Rahul.AshaSathi.repository.PatientRepository;
import com.Rahul.AshaSathi.repository.UserRepository;
import com.Rahul.AshaSathi.security.CurrentUser;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.jdbc.AutoConfigureTestDatabase;
import org.springframework.boot.test.autoconfigure.orm.jpa.DataJpaTest;
import org.springframework.context.annotation.Import;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.*;

@DataJpaTest(properties = {"spring.jpa.hibernate.ddl-auto=update", "spring.jpa.show-sql=false"})
@AutoConfigureTestDatabase(replace = AutoConfigureTestDatabase.Replace.NONE)
@Import({PatientService.class, FamilyService.class, com.fasterxml.jackson.databind.ObjectMapper.class})
@EnabledIfEnvironmentVariable(named = "ASHA_CONTRACT_DB_PORT", matches = "[0-9]{4,5}")
class SyntheticPersistenceContractTest {

    @Autowired FamilyRepository families;
    @Autowired FamilyService familyService;
    @Autowired PatientRepository patients;
    @Autowired PatientService patientService;
    @Autowired UserRepository users;

    @DynamicPropertySource
    static void useDisposableLoopbackDatabase(DynamicPropertyRegistry cfg) {
        cfg.add("spring.datasource.url", () -> "jdbc:postgresql://127.0.0.1:"
                + Integer.parseInt(System.getenv("ASHA_CONTRACT_DB_PORT")) + "/ashasathi_contract");
        cfg.add("spring.datasource.username", () -> "ashasathi_fixture");
        cfg.add("spring.datasource.password", () -> "discardable-test-db");
    }

    @AfterEach
    void clearAuthentication() {
        SecurityContextHolder.clearContext();
    }

    @Test
    void familyQueriesOnlyExposeVerifiedOwnershipAndLeaveLegacyRecordsIntact() {
        String owner = UUID.randomUUID() + "@example.invalid";
        var own = families.saveAndFlush(family(owner));
        var legacy = families.saveAndFlush(family(null));
        SecurityContextHolder.getContext().setAuthentication(
                UsernamePasswordAuthenticationToken.authenticated(owner, "", List.of()));
        assertEquals(owner, CurrentUser.email());
        assertEquals(List.of(own.getId()), families.findAllOwned(owner).stream().map(Family::getId).toList());
        assertTrue(families.findByIdOwned(legacy.getId(), owner).isEmpty());
        assertThrows(RuntimeException.class, () -> familyService.deleteFamilyById(legacy.getId()));
        assertTrue(families.findById(legacy.getId()).isPresent());
    }

    @Test
    @Transactional(propagation = Propagation.NOT_SUPPORTED)
    void simultaneousRetriesInsertOnlyOnePatientAndReturnTheSameId() throws Exception {
        var owner = new User();
        owner.setEmail(UUID.randomUUID() + "@example.invalid");
        owner.setUsername("Fabricated Test Account");
        var registered = users.saveAndFlush(owner);
        String key = "contract-fixture-" + UUID.randomUUID();

        try (var pool = Executors.newFixedThreadPool(2)) {
            var release = new CountDownLatch(1);
            var first = pool.submit(() -> {
                release.await(10, TimeUnit.SECONDS);
                return patientService.savePatient(request(key), registered).getId();
            });
            var second = pool.submit(() -> {
                release.await(10, TimeUnit.SECONDS);
                return patientService.savePatient(request(key), registered).getId();
            });
            release.countDown();
            assertEquals(first.get(20, TimeUnit.SECONDS), second.get(20, TimeUnit.SECONDS));
        }
        assertEquals(1, patients.findAllByClientTempIdAndUserId(key, registered.getId()).size());
    }

    private static Family family(String owner) {
        var family = new Family();
        family.setHeadOfFamily("Fabricated Test Family");
        family.setFamilyAddress("Fabricated address");
        family.setNumberOfMembers(1);
        family.setOwnerEmail(owner);
        return family;
    }

    private static PatientRequest request(String key) {
        var request = new PatientRequest();
        request.setClientTempId(key);
        request.setPatientName("Fabricated Test Patient");
        return request;
    }
}
