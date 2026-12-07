# Especificación de Arquitectura: Sistema Operativo Personal ("Secretario Digital")

## 1. Visión General y Topología de Nodos
Construir un ecosistema personal multiplataforma bajo un enfoque **Local-First (sin servidor 24/7)**, diseñado para operar como un secretario digital integral con **una única base de código en Flutter (Dart)** orientada exclusivamente a **Windows** y **Android**.

Unificar el stack en Flutter elimina la duplicación del modelo de dominio, migraciones de base de datos y motor de sincronización entre distintos lenguajes, reduciendo drásticamente los errores de paridad a futuro.

### Roles Funcionales de los Dispositivos
Aunque a nivel de datos todos los dispositivos operan como pares autónomos (multi-master offline), cada nodo cumple un rol funcional distinto:
1. **PC de Escritorio (Windows) — Nodo Principal:** Centro de comando completo con auto-arranque y ejecución en bandeja del sistema. Concentra planificación visual (Time-Blocking), metas/proyectos, análisis financiero, generación de backups automáticos de la base de datos y exportación de notas hacia Obsidian.
2. **Laptop (Windows) — Nodo Secundario:** Misma interfaz de escritorio orientada a movilidad y universidad (planificación, estudio y captura rápida mediante atajo de teclado global).
3. **Teléfono (Android) — Nodo Auxiliar:** Interfaz móvil minimalista sobre el mismo núcleo Dart, optimizada para captura sin fricción (widgets nativos de pantalla de inicio), ingesta biométrica desde Galaxy Watch 5 vía Health Connect y pre-captura local de gastos mediante notificaciones bancarias.

---

## 2. Arquitectura Local-First, Sincronización y Seguridad

### 2.1 Arquitectura del Software: Monolito Modular (Dart Pub Workspaces)
Para garantizar bajo acoplamiento y permitir agregar módulos nuevos sin afectar los existentes —sin incurrir en el costo de procesos separados, red interna o consumo de batería propio de microservicios distribuidos en móvil/escritorio— el proyecto adopta una arquitectura de **Monolito Modular** mediante **Dart Pub Workspaces**:

```text
peter_os/
├── app/                     # Shell de composición: navegación, DI y registro de módulos
└── packages/
    ├── core_contracts/      # Interfaces públicas, DTOs compartidos y Event Bus interno
    ├── core_sync/           # Motor HLC + JSONL append-only + base Drift/SQLite
    ├── feature_habits/      # Módulo aislado (domain + data + presentation + tests)
    ├── feature_finance/     # Módulo aislado
    ├── feature_health/      # Módulo aislado
    ├── feature_calendar/    # Módulo aislado
    ├── feature_goals/       # Módulo aislado
    └── feature_secretary/   # Módulo aislado (notificaciones, optimización y Obsidian)
```

* **Aislamiento forzado en compilación:** Ningún paquete `feature_*` puede declarar dependencia sobre otro `feature_*` en su `pubspec.yaml`. Toda comunicación entre módulos ocurre exclusivamente mediante interfaces en `core_contracts` y eventos de dominio en el **Event Bus interno** (ej. `feature_health` publica `SleepSyncedEvent` y `feature_secretary` lo consume sin acoplamiento directo).
* **Capas internas por módulo:** Cada paquete `feature_*` mantiene separación `domain/` (reglas en Dart puro), `data/` (repositorios sobre tablas Drift propias) y `presentation/` (vistas adaptativas Windows/Android).

### 2.2 Sincronización P2P sin Conflictos de Archivo (Append-Only + HLC)
* **Prohibición de sincronizar `.db` directamente:** Nunca se sincroniza el archivo SQLite vivo (riesgo de corrupción por WAL/locks). Cada dispositivo mantiene su propia base SQLite local.
* **Escritura particionada por dispositivo:** Cada cambio genera un evento inmutable almacenado en archivos JSON Lines dentro de la subcarpeta exclusiva del dispositivo emisor:
  `sync_root/events/<device_id>/<YYYY-MM-DD>_<batch_seq>.jsonl`
  Dado que cada nodo solo escribe en su propia carpeta y solo lee las carpetas ajenas, **Syncthing nunca genera archivos `.sync-conflict`**.
* **Estructura del Evento:** `event_id` (UUID v7), `device_id`, `hlc_timestamp` (Hybrid Logical Clock), `schema_version`, `entity_type`, `entity_id`, `operation` (`UPSERT` / `TOMBSTONE`), `payload_json`.
* **Resolución Determinista de Conflictos:**
  * Uso de **HLC (Hybrid Logical Clock)** en lugar de reloj de pared crudo para tolerar desfases horarios entre PC, laptop y teléfono.
  * Estrategia *Last-Write-Wins (LWW)* por campo/entidad ordenada por `(hlc_timestamp, device_id)`.
  * Eliminaciones implementadas mediante **soft-delete (`deleted_at` / tombstones)** para evitar que registros eliminados reaparezcan tras reconexiones tardías.
  * **Idempotencia:** Cada evento aplicado se registra por `event_id` y cada nodo remoto se consume incrementalmente mediante `sync_cursors`.
* **Transporte:** **Syncthing** en Windows (PC y Laptop) y **Syncthing-Fork** en Android, operando en red local, hotspot móvil o **Tailscale** cuando los equipos coinciden en línea.

### 2.3 Seguridad y Política de Backups
* **Cifrado en tránsito/carpeta compartida:** Cifrado autenticado (**AES-256-GCM**) opcional/recomendado para los lotes sincronizados (`.jsonl.enc`) usando una llave simétrica compartida entre los 3 dispositivos, protegiendo datos sensibles (finanzas, salud y bitácora) ante robo o pérdida de la laptop o el teléfono.
* **Syncthing no es backup:** Si un error lógico borra datos, Syncthing propagará el evento a los 3 nodos. El **Nodo Principal (PC)** ejecuta automáticamente un snapshot semanal comprimido de la SQLite (`VACUUM INTO`) en un directorio externo a la carpeta sincronizada (idealmente respaldado en disco externo o almacenamiento cifrado).

### 2.4 Flujo Biométrico del Reloj (Ingesta Idempotente)
`Galaxy Watch 5` $\xrightarrow{\text{Bluetooth}}$ `Samsung Health` $\xrightarrow{\text{Auto-Sync}}$ `Android Health Connect` $\xrightarrow{\text{Ventana 3-7 días}}$ `App Flutter Android (SQLite + JSONL)` $\xrightarrow{\text{Syncthing-Fork}}$ `Laptop / PC`

* Debido a que Samsung Health puede demorar en volcar datos hacia Health Connect y One UI restringe tareas en segundo plano, la ingesta en Android combina **sync oportunista al abrir la app/widget** con **`WorkManager` periódico** (con exclusión de optimización de batería), consultando siempre una **ventana móvil de los últimos 3 a 7 días** con escritura idempotente por fecha.

---

## 3. Módulos Funcionales

### Módulo A: Bitácora Diaria y Hábitos (`Daily Log`)
* **Hábitos Configurables (Dinámicos):** Interfaz rápida enfocada en 3 hábitos booleanos y 3 métricas numéricas/flotantes activas, pero modelados dinámicamente para poder archivar o reemplazar hábitos en el futuro **sin alterar ni perder el historial pasado**.
* **Momento Memorable del Día:** Nota breve diaria (*One Line a Day*) vinculada a la fecha junto con una puntuación opcional de energía percibida.

### Módulo B: Biometría Automatizada (`Health Sync`)
* Ingesta automática desde Health Connect:
  * **Sueño:** Duración total en minutos y marcas exactas de inicio/fin.
  * **Actividad física:** Conteo de pasos diarios.
  * **Recuperación (extensible):** Frecuencia cardíaca en reposo / HRV (si está disponible desde el reloj) para calibrar el indicador de energía del Módulo F.

### Módulo C: Salud Financiera (`Personal Ledger`)
* Registro de movimientos tipificados: **Ingresos (`INCOME`)**, **Gastos (`EXPENSE`)** y **Transferencias entre cuentas (`TRANSFER`)** para evitar inflar gastos/ingresos al mover dinero o pagar tarjetas.
* Precisión contable: montos almacenados como **enteros en unidad mínima (`amount_minor` / centavos)** junto con el código de moneda (`currency`, ej. moneda local y USD).
* **Gastos Recurrentes y Suscripciones:** Reglas periódicas para alquiler, transporte, gimnasio y suscripciones digitales, permitiendo proyectar el **saldo libre real** restante del mes.
* **Pre-captura Semiautomática en Android:** Servicio local (`NotificationListenerService` vía `MethodChannel` en Kotlin, 100% offline) que parsea notificaciones de bancos/billeteras y crea transacciones en estado `PENDING_REVIEW` para confirmar con un toque.

### Módulo D: Agenda, Time-Blocking y Modo Semestre
* Vista diaria y semanal con bloques horarios arrastrables (granularidad de 15/30 minutos).
* **Bloques Fijos con Recurrencia:** Soporte para reglas semanales (`RRULE` / plantillas de cursada) e **importación de horarios `.ics`** para cargar materias universitarias, traslados y entrenamiento sin carga manual repetitiva.
* **Bloques de Ejecución y Planificado vs. Ejecutado:** Tareas arrastradas al calendario con seguimiento de horario planificado vs. tiempo real ejecutado y estado (`PLANNED`, `COMPLETED`, `SKIPPED`, `PARTIAL`).

### Módulo E: Gestor de Metas y Proyectos (`OKRs & Tasks`)
* Jerarquía estricta: **Meta Macro** $\rightarrow$ **Proyecto** $\rightarrow$ **Tarea Accionable**.
* Cada tarea incluye duración estimada en minutos, fecha límite y **carga cognitiva** (`HIGH`, `MEDIUM`, `LOW`).
* Progreso de metas calculado dinámicamente a partir de tareas completadas (con opción de modo manual para KPIs no basados en tareas).
* **Hitos Rígidos (Exámenes / Entregas):** Fechas límite críticas capaces de sugerir bloques de preparación distribuidos hacia atrás en los huecos libres previos.

### Módulo F: Cerebro Secretario Local (`Notificaciones, Quick-Capture y Optimización`)
* **Notificaciones Locales Nativas:** Alertas programadas localmente en el dispositivo activo antes de cada bloque horario y al cierre del día, sin infraestructura push en la nube.
* **Quick-Capture Global en Windows:** Ejecución residente en bandeja del sistema (`tray_manager`) con atajo de teclado global (ej. `Ctrl+Alt+Space`) para registrar un gasto, hábito o tarea en menos de 3 segundos sin interrumpir el flujo de trabajo.
* **Motor de Optimización de Tiempo + Energía:** Algoritmo local que cruza huecos libres reales (descontando bloques fijos) con la duración estimada, prioridad y **carga cognitiva** de las tareas frente a la calidad del sueño reciente.
* **Integración con Obsidian (Nodo Principal):** Generación/actualización automática de *Daily Notes* en Markdown con **frontmatter YAML** (sueño, pasos, hábitos, balance diario y momento memorable) para habilitar consultas y analítica cruzada directa con Dataview.

---

## 4. Modelo de Datos Relacional (SQLite vía Drift)

Todas las entidades operacionales utilizan `UUID v7` o fechas ISO (`YYYY-MM-DD`) y soportan **soft-delete (`deleted_at`)** para sincronización segura:

1. **`sync_events`:** `event_id` (PK UUID), `device_id`, `hlc_timestamp`, `schema_version`, `entity_type`, `entity_id`, `operation`, `payload_json`, `applied_at`.
2. **`sync_cursors`:** `remote_device_id` (PK), `last_file_processed`, `last_line_offset`, `updated_at`.
3. **`habit_definitions`:** `id` (PK UUID), `name`, `value_type` (`BOOL`/`FLOAT`), `unit`, `target_value`, `display_order`, `is_active`, `archived_at`.
4. **`habit_logs`:** `id` (PK UUID), `habit_id` (FK), `date`, `value_num`, `updated_at`, `deleted_at`. *(Índice único en `habit_id, date`)*
5. **`daily_notes`:** `date` (PK), `memorable_moment`, `energy_score`, `updated_at`.
6. **`health_metrics`:** `date` (PK), `sleep_mins`, `sleep_start`, `sleep_end`, `steps`, `resting_hr`, `synced_at`.
7. **`accounts`:** `id` (PK UUID), `name`, `type`, `currency`, `initial_balance_minor`, `is_archived`, `updated_at`.
8. **`transactions`:** `id` (PK UUID), `timestamp`, `amount_minor`, `currency`, `type` (`INCOME`/`EXPENSE`/`TRANSFER`), `account_id` (FK), `to_account_id` (FK nullable), `category`, `status` (`CONFIRMED`/`PENDING_REVIEW`), `note`, `updated_at`, `deleted_at`.
9. **`recurring_rules`:** `id` (PK UUID), `entity_type` (`TRANSACTION`/`TIME_BLOCK`), `template_json`, `rrule`, `next_run_date`, `is_active`, `updated_at`.
10. **`goals`:** `id` (PK UUID), `title`, `description`, `deadline`, `status`, `progress_mode` (`AUTO`/`MANUAL`), `manual_progress_pct`, `updated_at`, `deleted_at`.
11. **`projects`:** `id` (PK UUID), `goal_id` (FK), `title`, `priority`, `color_hex`, `status`, `updated_at`, `deleted_at`.
12. **`tasks`:** `id` (PK UUID), `project_id` (FK), `title`, `estimated_mins`, `cognitive_load` (`HIGH`/`MEDIUM`/`LOW`), `is_completed`, `due_date`, `updated_at`, `deleted_at`.
13. **`time_blocks`:** `id` (PK UUID), `task_id` (FK nullable), `recurrence_id` (FK nullable), `title`, `planned_start`, `planned_end`, `actual_start`, `actual_end`, `is_fixed`, `status` (`PLANNED`/`COMPLETED`/`SKIPPED`/`PARTIAL`), `notify_mins_before`, `updated_at`, `deleted_at`.

---

## 5. Stack Tecnológico Unificado (100% Flutter)

* **Framework y Lenguaje:** Flutter (Desktop Windows + Mobile Android) con Dart.
* **Gestión de Estado y DI:** `flutter_riverpod`.
* **Base de Datos Local:** `drift` + `sqlite3_flutter_libs` (SQL tipado en tiempo de compilación, streams reactivos y pruebas automáticas de migraciones).
* **Sincronización y Criptografía:** Motor propio en Dart (HLC + JSONL append-only) + `uuid` (v7) + `cryptography` (AES-256-GCM) + `watcher` (monitoreo en tiempo real de archivos entrantes).
* **Transporte P2P:** **Syncthing** (Windows) + **Syncthing-Fork** (Android) + **Tailscale** (opcional para redes universitarias restrictivas).
* **Integración Windows Desktop:** `window_manager`, `tray_manager`, `launch_at_startup`, `hotkey_manager`, `local_notifier`.
* **Integración Android:** `home_widget`, `health` (Health Connect), `workmanager`, `flutter_local_notifications` y `MethodChannel` nativo (Kotlin) para `NotificationListenerService`.
* **Calendario Time-Blocking:** Grid personalizado con `Draggable`/`DragTarget` (control total sin restricciones de licencia) o `syncfusion_flutter_calendar` (bajo Community License).

---

## 6. Roadmap de Implementación por Fases

* **Fase 0: Spike Técnico de Validación (2–3 días)**
  * Prototipo mínimo en Android para validar lectura real de sueño y pasos del Galaxy Watch 5 vía Health Connect.
  * Prueba real de escritura/lectura de archivos JSONL entre Windows y Android usando Syncthing-Fork (validando permisos de almacenamiento en Android).
* **Fase 1: Núcleo Compartido + MVP Escritorio (Nodo Principal Windows)**
  * Implementar esquema completo en **Drift** con pruebas unitarias de migración.
  * Construir UI de escritorio para Bitácora Diaria (`habit_definitions`/`habit_logs`/`daily_notes`) y Finanzas (`accounts`, `transactions`, gastos recurrentes).
  * Configurar auto-arranque, bandeja del sistema y ventana de Quick-Capture con atajo global en Windows.
* **Fase 2: Motor de Sincronización P2P (HLC + JSONL) y Backups**
  * Implementar emisión de eventos append-only por `device_id`, `sync_cursors`, resolución LWW con HLC, cifrado AES-256-GCM y pruebas deterministas de conflictos/out-of-order.
  * Activar snapshots automáticos semanales de SQLite en el Nodo Principal.
  * Validar sincronización bidireccional **PC Escritorio $\leftrightarrow$ Laptop**.
* **Fase 3: Cliente Móvil Android (Nodo Auxiliar)**
  * Construir interfaz móvil minimalista reutilizando 100% de `domain/`, `data/` y `sync/`.
  * Implementar widgets de pantalla de inicio (hábitos booleanos y gasto rápido).
  * Integrar Health Connect (ventana móvil 3–7 días) y `NotificationListenerService` local para gastos `PENDING_REVIEW`.
  * Validar sincronización completa de los 3 nodos (**PC $\leftrightarrow$ Laptop $\leftrightarrow$ Teléfono**).
* **Fase 4: Metas, Modo Semestre y Time-Blocking**
  * Implementar jerarquía Metas $\rightarrow$ Proyectos $\rightarrow$ Tareas (con carga cognitiva).
  * Construir calendario semanal arrastrable con bloques fijos recurrentes, importación `.ics` y seguimiento planificado vs. ejecutado.
* **Fase 5: Cerebro Secretario e Integración con Obsidian**
  * Activar notificaciones locales programadas en Windows y Android.
  * Implementar algoritmo local de sugerencia de tareas en huecos libres ponderado por duración y energía/sueño.
  * Implementar exportador de *Daily Notes* con frontmatter YAML hacia la bóveda de Obsidian desde el Nodo Principal.
  * *Expansiones futuras:* Entrada por voz / lenguaje natural offline y analítica predictiva local de correlaciones.
