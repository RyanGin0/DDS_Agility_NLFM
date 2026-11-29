@echo off
setlocal
uv run --project "%~dp0." --locked --managed-python --no-python-downloads --python 3.12 python "%~dp0open_lab.py" %*
if errorlevel 1 (
    if "%~1"=="" pause
    exit /b 1
)
