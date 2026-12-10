#!/bin/bash
bash /init/SqlCmdStartup.sh &
exec /opt/mssql/bin/sqlservr
