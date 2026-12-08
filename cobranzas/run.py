"""Arranca el servidor:  python run.py"""
from app import crear_app

app = crear_app()

if __name__ == "__main__":
    app.run(host="127.0.0.1", port=5000, debug=True)
