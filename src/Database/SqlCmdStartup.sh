#!/bin/bash
sql() { /opt/mssql-tools18/bin/sqlcmd -C -b -S localhost -U sa -P "$MSSQL_SA_PASSWORD" "$@"; }

# attend que SQL Server réponde (3 minutes environ au maximum)
for i in $(seq 1 90); do sql -Q "SELECT 1" >/dev/null 2>&1 && break; sleep 2; done

# crée les bases seulement si elles n'existent pas
count=$(sql -h -1 -W -Q "SET NOCOUNT ON; SELECT COUNT(*) FROM sys.databases WHERE name LIKE 'dotnetgigs.%'")
if [ "$count" = "0" ]; then sql -i /init/SqlCmdScript.sql; fi
