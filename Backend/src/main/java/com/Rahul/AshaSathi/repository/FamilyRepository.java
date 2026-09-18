package com.Rahul.AshaSathi.repository;

import com.Rahul.AshaSathi.entity.Family;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import org.springframework.stereotype.Repository;

import java.util.List;
import java.util.Optional;

@Repository
public interface FamilyRepository extends JpaRepository<Family, Long> {
	List<Family> findAllByOrderByIdDesc();

	// Ownership-scoped variants. Rows with a NULL owner are legacy data created
	// before ownership existed and remain visible to every authenticated user;
	// backfill owner_email to tighten this fully.
	@Query("SELECT f FROM Family f WHERE f.id = :id AND (f.ownerEmail = :owner OR f.ownerEmail IS NULL)")
	Optional<Family> findByIdOwned(@Param("id") Long id, @Param("owner") String owner);

	@Query("SELECT f FROM Family f WHERE f.ownerEmail = :owner OR f.ownerEmail IS NULL ORDER BY f.id DESC")
	List<Family> findAllOwned(@Param("owner") String owner);

	Optional<Family> findByOwnerEmailAndClientRequestId(
			String ownerEmail,
			String clientRequestId
	);
}
