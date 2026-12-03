"""Corre todas las pruebas. Uso: python tests/correr_todo.py"""
import os, subprocess, sys, shutil
HERE = os.path.dirname(os.path.abspath(__file__))
tests = ["test_ejemplos.py", "test_protocolo.py", "test_sesion.py", "test_pipeline_fuzz.py"]
if shutil.which("llvm-mc"):
    tests.insert(0, "test_vs_llvm.py")
else:
    print("(llvm-mc no está instalado: se saltea la comparación del ensamblador contra LLVM)\n")
fails = []
for t in tests:
    print(f"===== {t}")
    args = [sys.executable, os.path.join(HERE, t)] + (["7", "1000"] if "fuzz" in t else [])
    if subprocess.call(args):
        fails.append(t)
print("\nTODO OK" if not fails else f"\nFALLARON: {', '.join(fails)}")
sys.exit(1 if fails else 0)
