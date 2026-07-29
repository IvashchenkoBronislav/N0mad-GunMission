-- ─────────────────────────────────────────────────────────────────────────────
-- N0mad-GunMission — sql/gunmission.sql   (MySQL 8 / MariaDB 10.6+, InnoDB, utf8mb4)
-- Виконується автоматично на старті ресурсу (server/migrate.lua, рішення Р-9).
-- Усі стейтменти ідемпотентні (CREATE TABLE IF NOT EXISTS) — безпечно щоразу.
-- ─────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS `gm_presets` (
  `id`            INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `preset_key`    VARCHAR(64)  NOT NULL,
  `name`          VARCHAR(96)  NOT NULL,
  `description`   VARCHAR(512) NULL,
  `preset_kind`   ENUM('faction','world') NOT NULL DEFAULT 'faction',
  `archetype`     VARCHAR(32)  NOT NULL DEFAULT 'sweep',
  `tier`          ENUM('T1','T2','T3') NOT NULL DEFAULT 'T2',
  `side`          ENUM('crime','state','any') NOT NULL DEFAULT 'crime',
  `enabled`       TINYINT(1)   NOT NULL DEFAULT 0,
  `version`       INT UNSIGNED NOT NULL DEFAULT 1,
  `schema_version` INT UNSIGNED NOT NULL DEFAULT 1,

  `start_boss`    TINYINT(1)   NOT NULL DEFAULT 0,
  `start_npc`     TINYINT(1)   NOT NULL DEFAULT 0,
  `start_auto`    TINYINT(1)   NOT NULL DEFAULT 0,

  `sched_min_s`   INT UNSIGNED NOT NULL DEFAULT 3600,
  `sched_max_s`   INT UNSIGNED NOT NULL DEFAULT 7200,
  `sched_windows` JSON NULL,
  `sched_clock`   ENUM('real','game') NOT NULL DEFAULT 'real',
  `min_online`    SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `max_concurrent` TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `next_at`       INT UNSIGNED NULL,

  `cooldown_s`    INT UNSIGNED NOT NULL DEFAULT 1800,
  `actor_cooldown_s` INT UNSIGNED NOT NULL DEFAULT 3600,
  `duration_s`    INT UNSIGNED NOT NULL DEFAULT 900,
  `min_players`   TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `max_players`   TINYINT UNSIGNED NOT NULL DEFAULT 8,
  `difficulty`    TINYINT UNSIGNED NOT NULL DEFAULT 2,
  `launch_min_grade` INT NOT NULL DEFAULT 0,     -- мін. грейд для запуску (0 = будь-хто, 999 = тільки бос)

  `reward_money`  INT UNSIGNED NOT NULL DEFAULT 0,
  `reward_org_pct` TINYINT UNSIGNED NOT NULL DEFAULT 50,
  `reward_items`  JSON NULL,

  `dispatch_enabled` TINYINT(1) NOT NULL DEFAULT 1,
  `dispatch_type`  VARCHAR(32) NOT NULL DEFAULT 'shooting',
  `dispatch_delay_s` SMALLINT UNSIGNED NOT NULL DEFAULT 30,
  `dispatch_priority` TINYINT UNSIGNED NOT NULL DEFAULT 3,

  `layout`        JSON NOT NULL,
  `created_by`    VARCHAR(64) NULL,
  `updated_by`    VARCHAR(64) NULL,
  `updated_at`    TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_preset_key` (`preset_key`),
  KEY `idx_sched` (`enabled`, `start_auto`, `next_at`),
  KEY `idx_kind`  (`preset_kind`, `enabled`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `gm_preset_access` (
  `id`          INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `preset_id`   INT UNSIGNED NOT NULL,
  `mode`        ENUM('allow','deny') NOT NULL DEFAULT 'allow',
  `actor_src`   ENUM('esx','nt','*') NOT NULL DEFAULT '*',
  `actor_id`    VARCHAR(32) NULL,
  `actor_kind`  ENUM('state','crime','civ') NULL,
  `min_grade`   SMALLINT NOT NULL DEFAULT 0,
  `require_duty` TINYINT(1) NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`),
  KEY `idx_preset` (`preset_id`),
  CONSTRAINT `fk_access_preset` FOREIGN KEY (`preset_id`)
    REFERENCES `gm_presets`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `gm_preset_locations` (
  `id`          INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `preset_id`   INT UNSIGNED NOT NULL,
  `label`       VARCHAR(64) NULL,
  `x` FLOAT NOT NULL, `y` FLOAT NOT NULL, `z` FLOAT NOT NULL,
  `heading`     FLOAT NOT NULL DEFAULT 0,
  `radius`      FLOAT NOT NULL DEFAULT 60,
  `weight`      TINYINT UNSIGNED NOT NULL DEFAULT 10,
  `cooldown_s`  INT UNSIGNED NOT NULL DEFAULT 0,
  `enabled`     TINYINT(1) NOT NULL DEFAULT 1,
  `layout_patch` JSON NULL,
  PRIMARY KEY (`id`),
  KEY `idx_preset` (`preset_id`, `enabled`),
  CONSTRAINT `fk_loc_preset` FOREIGN KEY (`preset_id`)
    REFERENCES `gm_presets`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `gm_runs` (
  `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `preset_id`     INT UNSIGNED NOT NULL,
  `preset_key`    VARCHAR(64) NOT NULL,
  `preset_kind`   ENUM('faction','world') NOT NULL,
  `location_id`   INT UNSIGNED NULL,
  `layout_version` INT UNSIGNED NOT NULL,
  `owner_key`     VARCHAR(48) NULL,
  `started_by`    VARCHAR(64) NULL,
  `start_mode`    ENUM('boss','npc','auto','admin','test') NOT NULL,
  `state`         ENUM('queued','arming','active','dormant','resolving',
                       'success','failed','cancelled','timeout','aborted')
                  NOT NULL DEFAULT 'queued',
  `stage_idx`     TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `is_test`       TINYINT(1) NOT NULL DEFAULT 0,
  `x` FLOAT NULL, `y` FLOAT NULL, `z` FLOAT NULL,
  `pd_call_id`    VARCHAR(64) NULL,
  `started_at`    INT UNSIGNED NOT NULL,
  `ended_at`      INT UNSIGNED NULL,
  `outcome_actor` VARCHAR(48) NULL,
  `reward_paid`   INT UNSIGNED NOT NULL DEFAULT 0,
  `state_blob`    JSON NULL,
  PRIMARY KEY (`id`),
  KEY `idx_active`   (`state`),
  KEY `idx_cooldown` (`preset_id`, `ended_at`),
  KEY `idx_actor_cd` (`owner_key`, `ended_at`),
  KEY `idx_loc_cd`   (`location_id`, `ended_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `gm_run_participants` (
  `run_id`      BIGINT UNSIGNED NOT NULL,
  `identifier`  VARCHAR(64) NOT NULL,
  `actor_key`   VARCHAR(48) NOT NULL,
  `static_id`   INT UNSIGNED NULL,
  `kills`       SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `damage`      INT UNSIGNED NOT NULL DEFAULT 0,
  `objective_score` INT NOT NULL DEFAULT 0,
  `downs`       SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `joined_at`   INT UNSIGNED NOT NULL,
  `left_at`     INT UNSIGNED NULL,
  `paid`        INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`run_id`, `identifier`),
  KEY `idx_actor` (`run_id`, `actor_key`),
  CONSTRAINT `fk_part_run` FOREIGN KEY (`run_id`)
    REFERENCES `gm_runs`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `gm_rewards_log` (
  `id`         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `run_id`     BIGINT UNSIGNED NULL,
  `actor_key`  VARCHAR(48) NULL,
  `identifier` VARCHAR(64) NULL,
  `channel`    ENUM('org','player','item') NOT NULL,
  `amount`     INT NOT NULL,
  `reason`     VARCHAR(64) NOT NULL,
  `ok`         TINYINT(1) NOT NULL DEFAULT 1,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_run` (`run_id`),
  KEY `idx_actor_time` (`actor_key`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `gm_vendors` (
  `id`        INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `preset_id` INT UNSIGNED NULL,
  `model`     VARCHAR(48) NOT NULL DEFAULT 's_m_y_dealer_01',
  `x` FLOAT NOT NULL, `y` FLOAT NOT NULL, `z` FLOAT NOT NULL, `heading` FLOAT NOT NULL DEFAULT 0,
  `label`     VARCHAR(64) NOT NULL DEFAULT 'Поговорити',
  `blip`      JSON NULL,
  `enabled`   TINYINT(1) NOT NULL DEFAULT 1,
  `created_by` VARCHAR(64) NULL,
  PRIMARY KEY (`id`),
  KEY `idx_preset` (`preset_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `gm_settings` (
  `key`   VARCHAR(64) NOT NULL,
  `value` TEXT NOT NULL,
  PRIMARY KEY (`key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
