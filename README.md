# Homelab Docker Server

Configuración de un servidor casero Linux montado reutilizando una torre ATX antigua con **Ubuntu Server 26.04.1 LTS** y **Docker Compose**. Aloja 6 contenedores en ejecución continua (stack full-stack + nube de archivos + acceso SSH web), **Adminer** bajo demanda, copias de seguridad diarias de base de datos y configuración, y vigilancia del disco con `smartd`.

[![Ubuntu Server](./assets/badges/ubuntu.svg)](https://ubuntu.com/download/server)
[![Docker](./assets/badges/docker.svg)](https://www.docker.com/)
[![Docker Compose](./assets/badges/compose.svg)](https://docs.docker.com/compose/)
[![PostgreSQL](./assets/badges/postgresql.svg)](https://www.postgresql.org/)

> **Portfolio y código:** [jorgefuentes.dev](https://jorgefuentes.dev) · [github.com/jorgefuentess9](https://github.com/jorgefuentess9)

---

## Hardware y estado del disco

| Componente | Especificación verificada | Notas |
| --- | --- | --- |
| **Formato / Fuente** | Torre ATX, fuente interna AC/220V (IEC C14) | Uso diario *headless* por SSH |
| **Placa base** | ASUS P8H77-M (BIOS 1306) | UEFI/BIOS y virtualización activa |
| **CPU** | Intel Core i5-3450 @ 3.10 GHz | 4 núcleos / 4 hilos, VT-x |
| **Memoria RAM** | 8 GB DDR3 (`6.7Gi` útiles) | Swap configurada: `4.0Gi` (`0B` usada) |
| **Almacenamiento** | WDC WD20EARX 2 TB HDD SATA | Volumen raíz LVM ampliado de 100 GB a `1.8T` |
| **Red** | Wi-Fi USB Realtek RTL88x2bu (5 GHz) | Sin cable hasta el router (Ethernet sin enlace) |
| **Sistema operativo** | Ubuntu Server 26.04.1 LTS | Kernel Linux 7.0, sin GUI ni cifrado LUKS |
| **Contenedores** | Docker 29.10.1 + Compose v5.8.1 | Instalados desde el repositorio oficial `apt` |

### Salud del disco (SMART)

Al tratarse de un disco mecánico WD Green con años de uso, audité su estado con `smartmontools` y dejé el servicio **`smartd`** activo para vigilarlo en segundo plano:

| Parámetro (`smartctl`) | Valor medido |
| --- | --- |
| **Estado general** | `PASSED` |
| **Horas de encendido** | `20.152 h` |
| **Sectores reasignados / pendientes / errores CRC** | `0` / `0` / `0` |
| **Temperatura** | `26 ºC` |
| **`Load_Cycle_Count`** | `181.081` *(corregido con `idle3ctl -d`, ver [Problemas resueltos](#problemas-reales-resueltos))* |

---

## Antes vs. Después

| Métrica | Antes (Windows 10) | Ahora (Ubuntu Server 26.04.1 LTS) |
| --- | --- | --- |
| **RAM usada** | ~3,4 GB en reposo | `1.0Gi` usados de `6.7Gi` totales con 6 contenedores activos (`5.7Gi` disponibles) |
| **Swap** | Paginación frecuente | `0B` usada de `4.0Gi` |
| **Disco mecánico (WD20EARX)** | Saturado al 100 % (>100 ms de latencia media) | `13G` usados de `1.8T` útiles en `/`, sin cuello de botella en reposo |
| **Administración** | Local con monitor y teclado | Remota por SSH y Apache Guacamole |

---

## Arquitectura y red

El stack separa los contenedores en dos redes bridge de Docker:

- **`app_net`:** `app-db` (`5432` interno), `app-api` (`3000` interno), `app-web` (`8080` en host) y `adminer` (`8082`, solo bajo demanda mediante `profiles: ["admin"]`). Ni `app-web` ni `adminer` están conectados a `infra_net`.
- **`infra_net`:** `filebrowser` (`8081`), `guacamole` (`8085`) y `guacd` (`4822` interno, único contenedor con `extra_hosts` hacia `host.docker.internal`).

**Notas reales sobre red y firewall:**
- El servidor funciona por **Wi-Fi USB (Realtek RTL88x2bu)** porque no llega cable de red hasta su ubicación (la interfaz Ethernet de la placa no tiene enlace).
- Los puertos publicados por Docker escuchan en **`0.0.0.0`** (accesibles desde toda la LAN) y **Docker inserta sus propias reglas saltándose `ufw`**. El acceso permanece acotado a la red local porque no hay puertos abiertos en el router.

```mermaid
flowchart LR
    Client["Cliente en la LAN (192.168.1.X)"]
    Peer["Segundo equipo en la LAN (copia scp)"]

    subgraph Host["Ubuntu Server 26.04.1 LTS (Host Docker)"]
        subgraph AppNet["Red bridge: app_net"]
            Web["app-web (Angular 21 + Nginx :8080)"]
            API["app-api (Node 22 + Express :3000 interno)"]
            DB[("app-db (postgres:16.16-alpine :5432 interno)")]
            Adminer["adminer:6.3.1 (:8082, perfil admin)"]
        end

        subgraph InfraNet["Red bridge: infra_net"]
            FB["filebrowser:v2.63.23-s6 (:8081)"]
            Guac["guacamole:1.6.0 (:8085 /guacamole)"]
            Guacd["guacd:1.6.0 (:4822 interno)"]
        end

        SSH["OpenSSH Server (host.docker.internal:22)"]
        LVM[("Volumen LVM 1.8T (/data y /backups)")]
        Cron["Cron 03:30 (scripts/backup-db.sh)"]
    end

    Client -- "HTTP :8080" --> Web
    Client -- "HTTP :8081" --> FB
    Client -- "HTTP :8082 (bajo demanda)" --> Adminer
    Client -- "HTTP :8085" --> Guac
    Client -- "SSH :22" --> SSH

    Web -- "Proxy inverso /api/" --> API
    API --> DB
    Adminer --> DB
    Guac --> Guacd
    Guacd -- "TCP :22 via host-gateway" --> SSH
    FB --> LVM
    Cron -- "pg_dump + config tar.gz" --> DB
    Cron -- "Retención 14 días" --> LVM
    LVM -- "Copia diaria scp" --> Peer
```

---

## Servicios y versiones fijadas

Todas las imágenes llevan versión exacta fijada (sin `:latest`) y límites explícitos de memoria (`mem_limit`). En operación habitual corren **6 contenedores** (tope conjunto: **2.048 MB**); `adminer` solo se levanta cuando hace falta inspeccionar la base de datos.

| Contenedor | Imagen / Stack | Red | Puerto | `mem_limit` | Función |
| --- | --- | --- | --- | --- | --- |
| `app-db` | `postgres:16.16-alpine` | `app_net` | `5432` *(interno)* | `512m` | Base de datos PostgreSQL con `healthcheck` (`pg_isready`) |
| `app-api` | Node 22 + Express + TS | `app_net` | `3000` *(interno)* | `512m` | API REST (`/api/health`), `NODE_OPTIONS="--max-old-space-size=384"` |
| `app-web` | Angular 21 + `nginx:alpine` | `app_net` | `8080` (LAN) | `128m` | Frontend SPA + proxy inverso `/api/` hacia `app-api` |
| `adminer` | `adminer:6.3.1` | `app_net` | `8082` (LAN, bajo demanda) | `128m` | Gestor web de PostgreSQL (`profiles: ["admin"]`) |
| `filebrowser` | `filebrowser/filebrowser:v2.63.23-s6` | `infra_net` | `8081` (LAN) | `256m` | Nube privada de archivos sobre el volumen LVM |
| `guacd` | `guacamole/guacd:1.6.0` | `infra_net` | `4822` *(interno)* | `128m` | Proxy de protocolos SSH/RDP con `extra_hosts` hacia el host |
| `guacamole` | `guacamole/guacamole:1.6.0` | `infra_net` | `8085` (`/guacamole`) | `512m` | Portal web remoto (`JAVA_OPTS="-Xmx384m"`) |

### Uso de Adminer bajo demanda

`adminer` no arranca con `docker compose up -d` para no dejar un cliente de base de datos abierto permanentemente:

```bash
# Levantar solo cuando haga falta
docker compose --profile admin up -d adminer

# Parar al terminar
docker compose stop adminer
```

---

## Evidencias (mediciones reales)

Salidas reales capturadas sobre el servidor con los 6 contenedores habituales activos (`adminer` detenido):

### Memoria (`free -h`) y disco (`df -h /`)

```text
               total        used        free      shared  buff/cache   available
Mem:           6.7Gi       1.0Gi       ...         ...         ...         5.7Gi
Swap:          4.0Gi          0B       4.0Gi

Filesystem                         Size  Used Avail Use% Mounted on
/dev/mapper/ubuntu--vg-ubuntu--lv  1.8T   13G  ...   ... /
```

### Consumo por contenedor (`docker stats --no-stream`)

| Contenedor | Memoria usada / Límite |
| --- | --- |
| `guacamole` | `168MiB / 512MiB` |
| `app-db` | `44.69MiB / 512MiB` |
| `app-api` | `16.66MiB / 512MiB` |
| `filebrowser` | `13.12MiB / 256MiB` |
| `guacd` | `10.46MiB / 128MiB` |
| `app-web` | `4.754MiB / 128MiB` |

---

## Estructura del repositorio

```text
homelab-docker-server/
├── assets/
│   └── badges/                     # Badges SVG locales del README
├── docker-compose.yml              # Stack con imágenes fijadas, redes y perfil admin
├── .env.example                    # Plantilla documentada de variables de entorno
├── .gitignore                      # Bloquea .env, *.db, *.sql.gz, *.tar.gz, backups/, data/, app/
├── .gitattributes                  # Fuerza finales de línea LF
├── filebrowser/
│   └── settings.json               # JSON mínimo válido para FileBrowser
├── guacamole/
│   ├── guacamole.properties        # Conexión interna hacia guacd:4822
│   └── user-mapping.example.xml    # Plantilla SSH con hash SHA-256
├── scripts/
│   └── backup-db.sh                # Backup diario de PostgreSQL + configuración
├── LICENSE                         # MIT
└── README.md
```

---

## Guía rápida de despliegue

### 1. Preparación base en Ubuntu Server

Tras instalar Ubuntu Server 26.04.1 LTS con OpenSSH Server y Docker desde el repositorio oficial `apt`:

```bash
# Ampliar el volumen LVM por defecto (100 GB) al resto del disco (1.8T)
sudo lvextend -l +100%FREE /dev/ubuntu-vg/ubuntu-lv
sudo resize2fs /dev/ubuntu-vg/ubuntu-lv
df -h /
```

### 2. Clonar y configurar `.env`

```bash
git clone https://github.com/jorgefuentess9/homelab-docker-server.git
cd homelab-docker-server

cp .env.example .env
chmod 600 .env

openssl rand -hex 16   # Para POSTGRES_PASSWORD y DATABASE_URL
openssl rand -hex 32   # Para JWT_SECRET
```

Edita `.env` con las credenciales generadas y sustituye `192.168.1.X` en `CORS_ORIGIN` por la IP local de tu servidor.

### 3. Preparar FileBrowser y Guacamole (hash SHA-256)

```bash
mkdir -p data backups
touch filebrowser/filebrowser.db

cp guacamole/user-mapping.example.xml guacamole/user-mapping.xml
chmod 600 guacamole/user-mapping.xml

# Generar hash SHA-256 en minúsculas sin guardar la contraseña en el historial de la shell
read -rs PASS; printf %s "$PASS" | sha256sum; unset PASS
```

Pega el hash resultante en el atributo `password` de `guacamole/user-mapping.xml` manteniendo `encoding="sha256"`.

### 4. Arrancar servicios

```bash
# Stack completo (requiere backend/ y frontend/ dentro de APP_DIR)
docker compose up -d --build

# Solo servicios de infraestructura (sin montar una app en ./app)
docker compose up -d filebrowser guacd guacamole
```

Comprobación rápida:

```bash
docker compose ps
curl -s http://127.0.0.1:8080/api/health
docker logs filebrowser   # Contraseña inicial generada para el usuario admin
```

---

## Estabilidad 24/7 y mantenimiento

1. **Bloquear suspensión e hibernación en `systemd`:**

   ```bash
   sudo systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
   ```

2. **Desactivar ahorro de energía del Wi-Fi USB (`udev` + `iw`):**

   ```bash
   sudo apt install -y iw

   echo 'ACTION=="add", SUBSYSTEM=="net", KERNEL=="wl*", RUN+="/usr/sbin/iw dev $name set power_save off"' \
     | sudo tee /etc/udev/rules.d/70-wifi-powersave.rules > /dev/null

   echo 'ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="0bda", ATTR{idProduct}=="b812", TEST=="power/control", ATTR{power/control}="on"' \
     | sudo tee /etc/udev/rules.d/70-wifi-usb-on.rules > /dev/null

   # Aplicar en caliente sustituyendo <tu-interfaz-wifi> (consúltala con `ip link`)
   sudo iw dev <tu-interfaz-wifi> set power_save off
   ```

3. **Actualizaciones de seguridad y vigilancia del disco:**
   - `unattended-upgrades` activo solo para parches de seguridad del sistema.
   - `smartmontools` / `smartd` vigilando el estado SMART del WD20EARX.
   - Instalación sin cifrado LUKS + `restart: unless-stopped` para recuperar el servicio automáticamente tras un corte eléctrico.

---

## Backups y restauración

El script [`scripts/backup-db.sh`](scripts/backup-db.sh) corre a diario a las `03:30` con `set -euo pipefail` y `umask 077`:

- **Base de datos:** `pg_dump --clean --if-exists` comprimido con `gzip`, verificado con `gzip -t` y comprobando que el contenido descomprimido no esté vacío.
- **Configuración:** archivo `config_<fecha>.tar.gz` con `guacamole/`, `filebrowser/settings.json`, `.env` y `docker-compose.yml`, validado con `tar -tzf`.
- **Retención local:** **14 días** mediante `find ... -mtime +13` (con `+14` se conservaban ~15 días).
- **Copia a segundo equipo de la LAN:** una tarea diaria copia automáticamente los backups por `scp` a un segundo equipo de la red local (solo cuando el servidor responde).
- **Pendiente (regla 3-2-1):** añadir una copia cifrada fuera de casa (por ejemplo `rclone crypt` o almacenamiento externo) para cubrir fallos físicos o robo en la vivienda.

### Programación en `cron` y restauración

```bash
chmod +x scripts/backup-db.sh
./scripts/backup-db.sh

(crontab -l 2>/dev/null | grep -v backup-db.sh; echo "30 3 * * * /ruta/al/repo/scripts/backup-db.sh >> /ruta/al/repo/backups/backup.log 2>&1") | crontab -
```

Restauración manual (probada sobre una base de datos temporal sin afectar a `app_db`; gracias a `--clean --if-exists` limpia objetos previos antes de recrearlos):

```bash
gunzip -c backups/app_db_YYYY-MM-DD_HH-MM.sql.gz \
  | docker exec -i app-db psql -U app_user -d app_db
```

---

## Problemas reales resueltos

- **Aparcado agresivo de cabezales en el WD Green (`Load_Cycle_Count` 181.081):** al revisar `smartctl` sobre el WD20EARX vi 181.081 ciclos de aparcado de cabezal. Este modelo viene de fábrica con `idle3 = 80` (aparca el cabezal a los 8 segundos de inactividad), lo que en un servidor 24/7 acelera mucho el desgaste mecánico. Lo desactivé con `idle3ctl -d` y dejé `smartd` vigilando el disco.
- **Adaptador Wi-Fi USB compatible con Linux sin compilar drivers:** descarté adaptadores basados en chipset `AIC8800` (sin soporte en el kernel) y elegí un Realtek `RTL88x2bu`, que funciona de serie con `rtw88_8822bu` desde el kernel 6.2+.
- **Partición raíz limitada a 100 GB tras instalar Ubuntu Server:** el instalador solo asignó 100 GB al volumen lógico por defecto pese a tener 2 TB; amplié el LVM y `ext4` a `1.8T` con `lvextend` y `resize2fs`.
- **FileBrowser fallando al arrancar (`unexpected end of JSON input`):** crear un `settings.json` vacío de 0 bytes rompe el arranque del contenedor; montar un JSON mínimo válido en [`filebrowser/settings.json`](filebrowser/settings.json) lo resolvió.
- **Conexión SSH al host desde Apache Guacamole:** inicialmente añadí `extra_hosts` en `guacamole`, pero quien abre realmente el socket TCP hacia el puerto 22 del host es `guacd`. Dejar `extra_hosts: ["host.docker.internal:host-gateway"]` únicamente en `guacd` hizo funcionar la terminal en el navegador.
- **Límites de memoria en Node y JVM:** fijar solo `mem_limit` en Docker puede provocar *OOM kills* si el recolector de basura calcula su heap sobre los `6.7Gi` del host; combinarlo con `NODE_OPTIONS="--max-old-space-size=384"` y `JAVA_OPTS="-Xmx384m"` mantiene el uso real muy por debajo del tope.

---

## Roadmap

- [x] Fijar versiones exactas de todas las imágenes Docker (sin `:latest`).
- [x] Pasar la contraseña de Apache Guacamole a hash SHA-256 (`encoding="sha256"`).
- [x] Activar `unattended-upgrades` para parches de seguridad automáticos.
- [x] Auditar SMART del disco, desactivar `idle3` en el WD Green y activar `smartd`.
- [x] Automatizar copia diaria de backups a un segundo equipo de la LAN por `scp`.
- [ ] Configurar **Tailscale** para acceso remoto seguro fuera de la LAN sin abrir puertos.
- [ ] Añadir copia cifrada fuera de casa para completar la regla 3-2-1.
- [ ] Desplegar monitorización ligera (**Uptime Kuma** o **Beszel**).
- [ ] Poner un reverse proxy con **Caddy** para dejar de acceder por puertos manuales (`8080`, `8081`, `8085`).

---

## Privacidad

Este repositorio solo incluye plantillas y configuración genérica (`192.168.1.X`, `tu_usuario`, nombres `app-*`). El [`.gitignore`](.gitignore) excluye `.env`, bases de datos locales (`*.db`), volcados (`*.sql.gz`, `*.tar.gz`), `backups/`, `data/`, `app/` y `guacamole/user-mapping.xml`.

---

## Autor

**Jorge Fuentes Aguilar**
- GitHub: [@jorgefuentess9](https://github.com/jorgefuentess9)
- Portfolio: [jorgefuentes.dev](https://jorgefuentes.dev)
