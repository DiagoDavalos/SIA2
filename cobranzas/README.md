# Sistema de Cobranzas: letras y control de morosidad
Flask + PostgreSQL. Producto diferenciador: simulación paso a paso del ciclo de una letra renovada.

## Puesta en marcha (Windows, VS Code)
1. Instala Python 3.11+ (marca "Add Python to PATH"), PostgreSQL con pgAdmin y VS Code.
2. Abre esta carpeta en VS Code (Archivo > Abrir carpeta) y una terminal (Ctrl+ñ).
3. Entorno virtual e instalación:
       python -m venv .venv
       .venv\Scripts\activate          (si PowerShell bloquea: Set-ExecutionPolicy -Scope Process Bypass)
       pip install -r requirements.txt
4. Copia `.env.example` como `.env` y escribe tu contraseña de PostgreSQL.
5. En pgAdmin: crea la base `sistema_cobranzas`, ejecuta `database/01_cobranzas_definitivo.sql`
   y luego `database/02_pruebas_cobranzas.sql` (debe decir TODAS LAS PRUEBAS PASARON).
6. Prueba la conexión:  `python run.py`  y abre http://127.0.0.1:5000/salud
7. Crea el administrador (otra terminal con .venv activo):  `python scripts/crear_admin.py`
8. Entra en http://127.0.0.1:5000 con ese usuario.

## Roles
- Cobrador: clientes, deudas, pagos, letras (consulta) y reportes.
- Supervisor: todo lo anterior + canjes, renovaciones, protestos, anulaciones y simulación.
- Administrador: todo + gestión de usuarios.

## Demo sugerida
Cliente > Deuda (emisión hoy) > Canje (3 letras) > Pago parcial > Renovación > Protesto > Reportes > Simulación.
