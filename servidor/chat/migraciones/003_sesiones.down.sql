-- NEXLIA Chat · migración 003 (bajada).
DROP TABLE chat_refresh_used;
ALTER TABLE chat_devices
  DROP KEY uq_chat_devices_public,
  DROP COLUMN public_id;
