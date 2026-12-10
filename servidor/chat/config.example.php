<?php
// Copia este archivo como config.php (en esta carpeta, fuera de api/) y complétalo.
// config.php nunca se sube a Git. La carpeta pública del servidor web debe ser solo api/.
return [
    'db_host' => 'localhost',
    'db_port' => 3306,
    'db_user' => 'CAMBIAR',
    'db_pass' => 'CAMBIAR',
    'db_name' => 'CAMBIAR',

    // Dos secretos distintos, de 32 caracteres o más. Generar con:
    //   php -r "echo bin2hex(random_bytes(32)), PHP_EOL;"
    'otp_pepper' => 'CAMBIAR',
    'ip_pepper'  => 'CAMBIAR',

    // Envío del código por SMS. 'ninguno' hasta contratar un proveedor: el inicio de sesión responde 503.
    'sms' => 'ninguno',

    // true solo si hay un proxy delante (Cloudflare, balanceador) que fija X-Forwarded-For y -Proto.
    'proxy_confiable' => false,
];
