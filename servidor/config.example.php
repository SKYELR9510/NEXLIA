<?php
// Copia este archivo como config.php (o, mejor, fuera de la carpeta publica) y completa los datos.
// config.php NO se sube al repositorio. Orden de busqueda:
//   1. la ruta de la variable de entorno NEXLIA_SPAM_CONFIG
//   2. ../nexlia_spam_config.php  (una carpeta por encima de la publica: recomendado)
//   3. config.php junto a spam_api.php
return [
    'db_host' => 'localhost',
    // 'db_port' => 3306,   // solo si no es el puerto estandar
    'db_name' => 'CAMBIAR_nombre_bd',
    'db_user' => 'CAMBIAR_usuario',
    'db_pass' => 'CAMBIAR_password',

    // La misma clave que pones en la app (Spam > Servidor). Larga y aleatoria.
    'api_clave' => 'CAMBIAR_por_una_clave_larga',

    // true: acepta tambien ?clave=... en la URL (versiones antiguas de la app).
    // La URL queda en los registros del servidor: ponlo en false cuando la app envie la clave
    // por cabecera X-Api-Key o en el cuerpo del POST.
    'clave_en_url' => true,

    // true solo si hay un proxy de confianza delante que pone X-Forwarded-For.
    'proxy_confiable' => false,

    // Limites contra abuso (se cuentan por huella de IP y por dispositivo).
    'limite_consultas_por_minuto' => 120,
    'limite_reportes_por_hora' => 30,
    'limite_reportes_por_dia_dispositivo' => 20,
    'limite_apelaciones_por_hora' => 5,

    // Un reporte deja de contar tras estos dias (salvo numeros confirmados a mano).
    'caducidad_dias' => 180,
];
