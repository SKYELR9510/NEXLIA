-- 001: endurecimiento del servidor de spam: limites de frecuencia, caducidad, apelaciones y huella de IP.

CREATE TABLE IF NOT EXISTS spam_limites (
  ambito  VARCHAR(16) NOT NULL,
  sujeto  CHAR(64)    NOT NULL,
  ventana INT         NOT NULL,
  cuenta  INT         NOT NULL DEFAULT 0,
  expira  INT         NOT NULL,
  PRIMARY KEY (ambito, sujeto, ventana),
  KEY idx_expira (expira)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS spam_apelaciones (
  numero      VARCHAR(15)  NOT NULL,
  dispositivo VARCHAR(64)  NOT NULL,
  motivo      VARCHAR(300) NOT NULL DEFAULT '',
  ip_huella   CHAR(64)     NOT NULL DEFAULT '',
  estado      VARCHAR(16)  NOT NULL DEFAULT 'pendiente',
  fecha       TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (numero, dispositivo)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

ALTER TABLE spam_reportes ADD COLUMN ip_huella CHAR(64) NOT NULL DEFAULT '';
ALTER TABLE spam_reportes ADD KEY idx_fecha (fecha);

ALTER TABLE spam_numeros ADD COLUMN confirmado TINYINT(1) NOT NULL DEFAULT 0;
ALTER TABLE spam_numeros ADD COLUMN ultimo_reporte TIMESTAMP NULL DEFAULT NULL;

-- Lo que ya habia: la fecha del ultimo cambio cuenta como ultimo reporte, y los numeros que se
-- marcaron a mano (sin reportes de telefonos detras) quedan confirmados para que no caduquen.
UPDATE spam_numeros SET ultimo_reporte = actualizado;
UPDATE spam_numeros SET confirmado = 1
 WHERE NOT EXISTS (SELECT 1 FROM spam_reportes r WHERE r.numero = spam_numeros.numero);
