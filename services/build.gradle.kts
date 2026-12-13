// 版本集中在這裡；各服務的 build.gradle.kts 只列自己的 dependencies
plugins {
    id("org.springframework.boot") version "3.2.12" apply false
    id("io.spring.dependency-management") version "1.1.7" apply false
}

allprojects {
    group = "poc.fx"
    version = "0.1.0"

    repositories {
        mavenCentral()
    }
}
