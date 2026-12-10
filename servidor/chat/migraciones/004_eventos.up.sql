-- NEXLIA Chat · migración 004 (subida). Preparada, NO desplegada.
-- Registro de cambios por usuario: es lo que lee /v1/sync. Sin contenido de mensajes.

CREATE TABLE chat_events (
  id              BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  user_id         BIGINT UNSIGNED NOT NULL,
  conversation_id BIGINT UNSIGNED NOT NULL,
  kind            ENUM('conversation','message','delivered','read') NOT NULL,
  message_id      BIGINT UNSIGNED NULL,
  actor_id        BIGINT UNSIGNED NOT NULL,
  created_at      TIMESTAMP(3)    NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  KEY ix_chat_events_user (user_id, id),
  KEY ix_chat_events_created (created_at),
  CONSTRAINT fk_chat_events_user FOREIGN KEY (user_id) REFERENCES chat_users (id) ON DELETE CASCADE,
  CONSTRAINT fk_chat_events_conv FOREIGN KEY (conversation_id) REFERENCES chat_conversations (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
