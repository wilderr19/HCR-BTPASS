# ⚡ HCR-BTPASS · Instalador Universal HCR Server

Instalador universal y panel de administración para activar **HCR Server** en cualquier VPS Linux (**Oracle Cloud ARM64 `aarch64`** y **`x86_64` / `amd64`**) sin conflictos con ChumoGH, OpenSSH ni otros servicios.

## ✨ Características
- **Detección automática de arquitectura:** instala el binario nativo compilado para **ARM64 (Oracle Cloud Ampere)** o **x86_64**.
- **Compatible con Ubuntu 20.04 / 22.04 / 24.04 y Debian 11 / 12.**
- **Modo `auto` (Plain + TLS en un solo puerto)**, además de `plain` y `tls` con certificado autofirmado automático o personalizado.
- **Convive con tus servicios actuales:** verifica si el puerto está ocupado antes de instalar y utiliza tus mismos usuarios SSH locales (`127.0.0.1:22`).
- **Listo para Oracle Cloud:** aplica y guarda automáticamente las reglas de `iptables` / `ufw`.
- **Panel interactivo (`hcr`):** gestión de puerto, modo, límites, prueba real de handshake, firewall y logs en vivo.

## 🚀 Instalación en 1 comando

Ejecuta como `root` (o con `sudo`):

```bash
sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/wilderr19/HCR-BTPASS/main/install.sh)"
```

Una vez instalado, abre el panel en cualquier momento ejecutando:

```bash
sudo hcr
```

## 📌 Nota para Oracle Cloud
Además de la regla interna de `iptables` que el instalador abre automáticamente, recuerda habilitar el puerto TCP elegido (por defecto **`8880`**) en las **Ingress Rules (Security List)** de tu VCN en el panel web de Oracle Cloud.
