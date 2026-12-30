# 8.3: 8.2 entra en EOL de seguridad en dic-2026; el codigo del lab es compatible.
FROM php:8.3-apache

# Containment (nivel imagen, no .htaccess, que un webshell puede
# sobrescribir): lab-security.conf desactiva PHP en los directorios
# escribibles con php_admin_flag, que no se puede sobreescribir desde .htaccess.
COPY lab-security.conf /etc/apache2/conf-available/lab-security.conf
RUN a2enconf lab-security

RUN docker-php-ext-install pdo_mysql

RUN a2enmod rewrite headers

# Security headers para Apache
RUN echo "ServerTokens Prod" >> /etc/apache2/apache2.conf \
    && echo "ServerSignature Off" >> /etc/apache2/apache2.conf \
    && echo "Header always set X-Frame-Options DENY" >> /etc/apache2/apache2.conf \
    && echo "Header always set X-Content-Type-Options nosniff" >> /etc/apache2/apache2.conf \
    && echo "Header always set Referrer-Policy no-referrer" >> /etc/apache2/apache2.conf

# Correr como usuario no-root
USER www-data
