FROM mcr.microsoft.com/mssql/server:2022-latest
ENV ACCEPT_EULA=Y
COPY entrypoint.sh SqlCmdStartup.sh SqlCmdScript.sql /init/
CMD ["/bin/bash", "/init/entrypoint.sh"]
