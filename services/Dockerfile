# 四個服務共用這個 Dockerfile，以 --build-arg SERVICE=<模組名稱> 選擇要打包哪一個。
#
# build stage 固定跑在本機的 CPU 架構（$BUILDPLATFORM）：jar 與 CPU 架構無關，
# 這樣在 Apple Silicon 上替 x86 的 EKS node 建 image 時，Gradle 不必經過模擬器。
FROM --platform=$BUILDPLATFORM gradle:8.10-jdk21 AS build
WORKDIR /src
COPY . .
RUN gradle bootJar --no-daemon

FROM eclipse-temurin:21-jre-alpine
ARG SERVICE
RUN addgroup -S app && adduser -S app -G app
USER app
COPY --from=build /src/${SERVICE}/build/libs/app.jar /app/app.jar
EXPOSE 8080
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-jar", "/app/app.jar"]
