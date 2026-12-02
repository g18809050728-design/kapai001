
/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;
/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;
/*!50503 SET NAMES utf8mb4 */;
/*!40103 SET @OLD_TIME_ZONE=@@TIME_ZONE */;
/*!40103 SET TIME_ZONE='+00:00' */;
/*!40014 SET @OLD_UNIQUE_CHECKS=@@UNIQUE_CHECKS, UNIQUE_CHECKS=0 */;
/*!40014 SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS=0 */;
/*!40101 SET @OLD_SQL_MODE=@@SQL_MODE, SQL_MODE='NO_AUTO_VALUE_ON_ZERO' */;
/*!40111 SET @OLD_SQL_NOTES=@@SQL_NOTES, SQL_NOTES=0 */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `admin_audit_log` (
  `audit_id` bigint NOT NULL AUTO_INCREMENT,
  `actor_id` char(36) DEFAULT NULL,
  `operation` varchar(80) NOT NULL,
  `object_id` char(36) DEFAULT NULL,
  `result` varchar(40) NOT NULL,
  `request_id` char(36) NOT NULL,
  `created_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  `reason` varchar(500) DEFAULT NULL,
  PRIMARY KEY (`audit_id`),
  KEY `actor_id` (`actor_id`),
  KEY `admin_audit_by_operation` (`operation`,`audit_id`),
  KEY `admin_audit_by_target` (`object_id`,`operation`,`audit_id`),
  CONSTRAINT `admin_audit_log_ibfk_1` FOREIGN KEY (`actor_id`) REFERENCES `users` (`user_id`) ON DELETE SET NULL
) ENGINE=InnoDB AUTO_INCREMENT=41 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `admin_nickname_changes` (
  `change_id` bigint unsigned NOT NULL AUTO_INCREMENT,
  `user_id` char(36) NOT NULL,
  `old_nickname` varchar(40) NOT NULL,
  `new_nickname` varchar(40) NOT NULL,
  `reason` varchar(500) NOT NULL,
  `changed_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  PRIMARY KEY (`change_id`),
  KEY `user_id` (`user_id`,`change_id`),
  CONSTRAINT `admin_nickname_changes_ibfk_1` FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `alembic_version` (
  `version_num` varchar(32) NOT NULL,
  PRIMARY KEY (`version_num`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `auth_sessions` (
  `token_hash` char(64) NOT NULL,
  `user_id` char(36) NOT NULL,
  `expires_at` datetime(6) NOT NULL,
  `mfa` tinyint(1) NOT NULL DEFAULT '0',
  PRIMARY KEY (`token_hash`),
  KEY `expires_at` (`expires_at`),
  KEY `user_id` (`user_id`),
  CONSTRAINT `auth_sessions_ibfk_1` FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `auth_tokens` (
  `token_hash` char(64) NOT NULL,
  `user_id` char(36) NOT NULL,
  `kind` enum('verify','reset') NOT NULL,
  `expires_at` datetime(6) NOT NULL,
  PRIMARY KEY (`token_hash`),
  KEY `expires_at` (`expires_at`),
  KEY `user_id` (`user_id`),
  CONSTRAINT `auth_tokens_ibfk_1` FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `feedback_screenshots` (
  `feedback_id` char(36) NOT NULL,
  `position` tinyint unsigned NOT NULL,
  `width` smallint unsigned NOT NULL,
  `height` smallint unsigned NOT NULL,
  `image` mediumblob NOT NULL,
  PRIMARY KEY (`feedback_id`,`position`),
  CONSTRAINT `feedback_screenshots_ibfk_1` FOREIGN KEY (`feedback_id`) REFERENCES `player_feedback` (`feedback_id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `feedback_triage` (
  `feedback_id` char(36) NOT NULL,
  `status` varchar(16) NOT NULL,
  `note` varchar(1600) NOT NULL,
  `updated_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  PRIMARY KEY (`feedback_id`),
  CONSTRAINT `feedback_triage_ibfk_1` FOREIGN KEY (`feedback_id`) REFERENCES `player_feedback` (`feedback_id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `game_events` (
  `event_id` char(36) NOT NULL,
  `event_type` varchar(40) NOT NULL,
  `user_id` char(36) DEFAULT NULL,
  `visitor_id` char(36) DEFAULT NULL,
  `match_id` char(36) DEFAULT NULL,
  `data` json DEFAULT NULL,
  `received_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  PRIMARY KEY (`event_id`),
  UNIQUE KEY `match_id` (`match_id`,`event_type`),
  KEY `event_type` (`event_type`,`received_at`),
  KEY `user_id` (`user_id`),
  CONSTRAINT `game_events_ibfk_1` FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`) ON DELETE CASCADE,
  CONSTRAINT `game_events_ibfk_2` FOREIGN KEY (`match_id`) REFERENCES `matches` (`match_id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `match_players` (
  `match_id` char(36) NOT NULL,
  `user_id` char(36) NOT NULL,
  `seat_no` smallint unsigned NOT NULL,
  `client_run_id` varchar(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin DEFAULT NULL,
  `character_id` varchar(80) NOT NULL,
  `difficulty` varchar(20) NOT NULL,
  `result` json DEFAULT NULL,
  `detail` json DEFAULT NULL,
  PRIMARY KEY (`match_id`,`seat_no`),
  UNIQUE KEY `match_id` (`match_id`,`user_id`),
  UNIQUE KEY `user_id` (`user_id`,`client_run_id`),
  CONSTRAINT `match_players_ibfk_1` FOREIGN KEY (`match_id`) REFERENCES `matches` (`match_id`) ON DELETE CASCADE,
  CONSTRAINT `match_players_ibfk_2` FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `matches` (
  `match_id` char(36) NOT NULL,
  `mode` varchar(20) NOT NULL DEFAULT 'solo',
  `source` varchar(24) NOT NULL DEFAULT 'client_reported',
  `status` enum('active','finished','abandoned') NOT NULL DEFAULT 'active',
  `game_version` varchar(80) NOT NULL,
  `manifest_id` varchar(80) NOT NULL,
  `started_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  `finished_at` datetime(6) DEFAULT NULL,
  `first_battle_at` datetime(6) DEFAULT NULL,
  PRIMARY KEY (`match_id`),
  KEY `mode` (`mode`,`source`,`started_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `player_feedback` (
  `feedback_id` char(36) NOT NULL,
  `user_id` char(36) NOT NULL,
  `submission_id` char(36) NOT NULL,
  `payload_hash` char(64) NOT NULL,
  `category` varchar(16) NOT NULL,
  `title` varchar(100) NOT NULL,
  `description` text NOT NULL,
  `build_version` varchar(80) NOT NULL,
  `created_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  PRIMARY KEY (`feedback_id`),
  UNIQUE KEY `user_id` (`user_id`,`submission_id`),
  KEY `created_at` (`created_at`,`feedback_id`),
  KEY `category` (`category`,`created_at`,`feedback_id`),
  CONSTRAINT `player_feedback_ibfk_1` FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `rate_limits` (
  `bucket` char(64) NOT NULL,
  `window_start` bigint NOT NULL,
  `attempts` int unsigned NOT NULL,
  PRIMARY KEY (`bucket`,`window_start`),
  KEY `window_start` (`window_start`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `save_receipts` (
  `user_id` char(36) NOT NULL,
  `slot_key` enum('current_run','profile') NOT NULL,
  `request_id` char(36) NOT NULL,
  `cloud_revision` bigint unsigned NOT NULL,
  `checksum` char(64) NOT NULL,
  `created_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  PRIMARY KEY (`user_id`,`slot_key`,`request_id`),
  KEY `receipt_retention` (`created_at`),
  CONSTRAINT `save_receipts_ibfk_1` FOREIGN KEY (`user_id`, `slot_key`) REFERENCES `save_slots` (`user_id`, `slot_key`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `save_slots` (
  `user_id` char(36) NOT NULL,
  `slot_key` enum('current_run','profile') NOT NULL,
  `cloud_revision` bigint unsigned NOT NULL DEFAULT '0',
  PRIMARY KEY (`user_id`,`slot_key`),
  CONSTRAINT `save_slots_ibfk_1` FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `save_versions` (
  `user_id` char(36) NOT NULL,
  `slot_key` enum('current_run','profile') NOT NULL,
  `cloud_revision` bigint unsigned NOT NULL,
  `request_id` char(36) NOT NULL,
  `run_id` varchar(80) DEFAULT NULL,
  `run_revision` bigint unsigned DEFAULT NULL,
  `schema_version` int unsigned NOT NULL,
  `content_version` varchar(80) NOT NULL,
  `content_hash` varchar(80) NOT NULL,
  `manifest_id` varchar(80) NOT NULL,
  `checksum` char(64) NOT NULL,
  `snapshot` mediumblob NOT NULL,
  `saved_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  PRIMARY KEY (`user_id`,`slot_key`,`cloud_revision`),
  UNIQUE KEY `user_id` (`user_id`,`slot_key`,`request_id`),
  CONSTRAINT `save_versions_ibfk_1` FOREIGN KEY (`user_id`, `slot_key`) REFERENCES `save_slots` (`user_id`, `slot_key`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `stats_adjustments` (
  `record_id` char(36) NOT NULL,
  `match_id` char(36) DEFAULT NULL,
  `started_at` datetime(6) DEFAULT NULL,
  `game_version` varchar(80) DEFAULT NULL,
  `character_id` varchar(80) DEFAULT NULL,
  `difficulty` varchar(20) DEFAULT NULL,
  `first_battle` tinyint unsigned DEFAULT NULL,
  `finished` tinyint unsigned DEFAULT NULL,
  `excluded` tinyint unsigned NOT NULL DEFAULT '0',
  `reason` varchar(500) NOT NULL,
  `revision` int unsigned NOT NULL DEFAULT '1',
  PRIMARY KEY (`record_id`),
  UNIQUE KEY `match_id` (`match_id`),
  KEY `started_at` (`started_at`),
  CONSTRAINT `stats_adjustments_ibfk_1` FOREIGN KEY (`match_id`) REFERENCES `matches` (`match_id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `users` (
  `user_id` char(36) NOT NULL,
  `email` varchar(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin DEFAULT NULL,
  `nickname` varchar(40) NOT NULL,
  `password_hash` varchar(255) NOT NULL,
  `role` enum('player','admin') NOT NULL DEFAULT 'player',
  `verified_at` datetime(6) DEFAULT NULL,
  `totp_secret` varchar(64) DEFAULT NULL,
  `last_totp_step` bigint DEFAULT NULL,
  `created_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  `username` varchar(24) CHARACTER SET ascii COLLATE ascii_bin DEFAULT NULL,
  `activated_at` datetime(6) DEFAULT NULL,
  `last_login_at` datetime(6) DEFAULT NULL,
  PRIMARY KEY (`user_id`),
  UNIQUE KEY `email` (`email`),
  UNIQUE KEY `users_username_unique` (`username`),
  KEY `users_created_at` (`created_at`,`user_id`),
  KEY `users_last_login_at` (`last_login_at`,`user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40103 SET TIME_ZONE=@OLD_TIME_ZONE */;

/*!40101 SET SQL_MODE=@OLD_SQL_MODE */;
/*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;
/*!40014 SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS */;
/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
/*!40111 SET SQL_NOTES=@OLD_SQL_NOTES */;

