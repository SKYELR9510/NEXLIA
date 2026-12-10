-- NEXLIA Chat · migración 003 (subida). Preparada, NO desplegada.
-- Identificador público de dispositivo y registro de tokens de renovación ya usados.

ALTER TABLE chat_devices
  ADD COLUMN public_id CHAR(26) NULL AFTER user_id,
  ADD UNIQUE KEY uq_chat_devices_public (public_id);

-- Si llega un token que ya está aquí, alguien lo copió: se revoca toda su familia.
CREATE TABLE chat_refresh_used (
  refresh_hash    BINARY(32)   NOT NULL PRIMARY KEY,
  refresh_family  BINARY(16)   NOT NULL,
  used_at         TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  KEY ix_chat_refresh_used_at (used_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Corrige la 002: en MariaDB y MySQL 5.7 la primera columna TIMESTAMP sin valor por defecto se
-- actualiza sola en cada UPDATE, y eso rompía el contador de límites de frecuencia.
ALTER TABLE chat_rate_limits
  MODIFY window_start TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP;
