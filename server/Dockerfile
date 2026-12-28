FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src

COPY src/FieldSync.Api/FieldSync.Api.csproj src/FieldSync.Api/
RUN dotnet restore src/FieldSync.Api/FieldSync.Api.csproj --disable-parallel

COPY src/FieldSync.Api/ src/FieldSync.Api/
RUN dotnet publish src/FieldSync.Api/FieldSync.Api.csproj -c Release -o /app/publish --no-restore

FROM mcr.microsoft.com/dotnet/aspnet:10.0 AS final
WORKDIR /app
COPY --from=build /app/publish .
EXPOSE 8080
ENTRYPOINT ["dotnet", "FieldSync.Api.dll"]
