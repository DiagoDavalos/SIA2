"""Crea el primer Administrador con la contraseña protegida con Argon2.

Uso (desde la carpeta cobranzas, con el entorno virtual activo):
    python scripts/crear_admin.py
"""
import getpass
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import psycopg
from argon2 import PasswordHasher

from config import Config


def pedir(texto, minimo=1):
    while True:
        valor = input(texto).strip()
        if len(valor) >= minimo:
            return valor
        print(f"  Debe tener al menos {minimo} caracteres.")


def main():
    print("=== Crear usuario Administrador ===")
    usuario = pedir("Nombre de usuario (4-40, sin espacios): ", 4)
    nombre = pedir("Nombre completo: ")
    correo = input("Correo (opcional): ").strip() or None
    while True:
        clave = getpass.getpass("Contraseña (mínimo 8): ")
        if len(clave) < 8:
            print("  Muy corta.")
            continue
        if clave != getpass.getpass("Repite la contraseña: "):
            print("  No coinciden.")
            continue
        break

    hash_ = PasswordHasher().hash(clave)
    try:
        with psycopg.connect(host=Config.DB_HOST, port=Config.DB_PORT, dbname=Config.DB_NAME,
                             user=Config.DB_USER, password=Config.DB_PASSWORD) as conn:
            conn.execute(
                """INSERT INTO usuario (id_rol, nombre_usuario, contrasena_hash, nombre_completo, correo)
                   VALUES ((SELECT id_rol FROM rol WHERE nombre = 'Administrador'), %s, %s, %s, %s)""",
                (usuario, hash_, nombre, correo))
        print(f"\n✅ Administrador «{usuario}» creado. Ya puedes iniciar sesión en el sistema.")
    except psycopg.Error as e:
        print("\n❌ No se pudo crear el usuario:", e.diag.message_primary or e)
        sys.exit(1)


if __name__ == "__main__":
    main()
