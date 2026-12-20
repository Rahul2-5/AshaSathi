
package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.dto.CreateTaskRequest;
import com.Rahul.AshaSathi.dto.PatientRequest;
import com.Rahul.AshaSathi.entity.Family;
import com.Rahul.AshaSathi.entity.Task;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.FamilyRepository;
import com.Rahul.AshaSathi.repository.PatientRepository;
import com.Rahul.AshaSathi.repository.TaskRepository;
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

import java.time.LocalDate;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.*;

@DataJpaTest(properties = {"spring.jpa.hibernate.ddl-auto=update", "spring.jpa.show-sql=false"})
@AutoConfigureTestDatabase(replace = AutoConfigureTestDatabase.Replace.NONE)
@Import({PatientService.class, FamilyService.class, TaskService.class, TaskWorkday.class,
        com.fasterxml.jackson.databind.ObjectMapper.class})
@EnabledIfEnvironmentVariable(named = "ASHA_CONTRACT_DB_PORT", matches = "[0-9]{4,5}")
class SyntheticPersistenceContractTest {

    @Autowired FamilyRepository families;
    @Autowired FamilyService familyService;
    @Autowired PatientRepository patients;
    @Autowired PatientService patientService;
    @Autowired UserRepository users;
    @Autowired TaskService taskService;
    @Autowired TaskRepository tasks;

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

    @Test
    @Transactional(propagation = Propagation.NOT_SUPPORTED)
    void concurrentTaskCreatesForAnAccountUseOneIdAndKeepTheQueuedDate() throws Exception {
        var owner = registerFixtureUser();
        String key = UUID.randomUUID().toString();
        var queuedDate = LocalDate.of(2024, 11, 2);

        Long id;
        try (var pool = Executors.newFixedThreadPool(2)) {
            var release = new CountDownLatch(1);
            var first = pool.submit(() -> {
                release.await(10, TimeUnit.SECONDS);
                return taskService.createTask(taskRequest(key, queuedDate), owner);
            });
            var second = pool.submit(() -> {
                release.await(10, TimeUnit.SECONDS);
                return taskService.createTask(taskRequest(key, queuedDate), owner);
            });
            release.countDown();
            var firstResult = first.get(20, TimeUnit.SECONDS);
            var secondResult = second.get(20, TimeUnit.SECONDS);
            id = firstResult.id();
            assertEquals(id, secondResult.id());
            assertEquals(key, secondResult.clientRequestId());
            assertEquals(queuedDate.toString(), secondResult.createdDate());
        }
        assertEquals(List.of(id), tasks.findByUserIdAndCreatedDate(owner.getId(), queuedDate.toString())
                .stream().map(Task::getId).toList());
    }

    @Test
    @Transactional(propagation = Propagation.NOT_SUPPORTED)
    void ordinaryAccountScopeAndLateReplayRemainSafeAfterEditAndDelete() {
        var firstOwner = registerFixtureUser();
        var secondOwner = registerFixtureUser();
        String key = UUID.randomUUID().toString();
        var createdDate = LocalDate.of(2024, 11, 2);
        var first = taskService.createTask(taskRequest(key, createdDate), firstOwner);
        var second = taskService.createTask(taskRequest(key, createdDate), secondOwner);
        assertNotEquals(first.id(), second.id());
        assertEquals(List.of(second.id()), tasks.findByUserIdAndCreatedDate(secondOwner.getId(), createdDate.toString())
                .stream().map(Task::getId).toList());

        var edit = new Task();
        edit.setTitle("Newer fixture title");
        taskService.updateTask(first.id(), edit, firstOwner.getId());
        assertEquals("Newer fixture title",
                taskService.createTask(taskRequest(key, createdDate), firstOwner).title());

        taskService.deleteTask(first.id(), firstOwner.getId());
        var replay = taskService.createTask(taskRequest(key, createdDate), firstOwner);
        assertEquals(first.id(), replay.id());
        assertTrue(replay.deleted());
        assertTrue(tasks.findByUserIdAndCreatedDate(firstOwner.getId(), createdDate.toString()).isEmpty());
        assertEquals(second.id(), taskService.createTask(taskRequest(key, createdDate), secondOwner).id());
    }

    private User registerFixtureUser() {
        var owner = new User();
        owner.setEmail(UUID.randomUUID() + "@example.invalid");
        owner.setUsername("Fabricated Test Account");
        return users.saveAndFlush(owner);
    }

    private static CreateTaskRequest taskRequest(String key, LocalDate workday) {
        return new CreateTaskRequest("Fixture title", "Fixture notes", "PENDING", key, workday);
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
