allprojects {
    repositories {
        google()
        mavenCentral()
    }

    // Глушим warning'и о deprecated source/target value 8 в зависимостях,
    // на которые мы не можем повлиять напрямую.
    tasks.withType<JavaCompile>().configureEach {
        // Полностью отключаем javac-warning'и для зависимостей, на которые
        // мы не можем повлиять (deprecated API в flutter_webrtc и т.п.).
        options.compilerArgs.addAll(
            listOf(
                "-Xlint:none",
                "-nowarn",
                "-Xlint:-options",
                "-Xlint:-deprecation",
                "-Xlint:-removal",
                "-Xlint:-unchecked",
            ),
        )
        options.isWarnings = false
        options.isDeprecation = false
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    // Жёстко переопределяем все JavaCompile- и KotlinCompile-таски на JVM 11.
    // Это аккуратнее, чем DSL-конфигурация плагинов, и срабатывает даже если
    // плагин зашит на 1.8. configureEach лениво применяется при создании таски.
    tasks.withType<JavaCompile>().configureEach {
        sourceCompatibility = JavaVersion.VERSION_11.toString()
        targetCompatibility = JavaVersion.VERSION_11.toString()
        // Полностью отключаем javac-warning'и для зависимостей, на которые
        // мы не можем повлиять (deprecated API в flutter_webrtc и т.п.).
        options.compilerArgs.addAll(
            listOf(
                "-Xlint:none",
                "-nowarn",
                "-Xlint:-options",
                "-Xlint:-deprecation",
                "-Xlint:-removal",
                "-Xlint:-unchecked",
            ),
        )
        options.isWarnings = false
        options.isDeprecation = false
    }
    tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
        compilerOptions {
            jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11)
            // Kotlin 2.x компилятор больше не поддерживает language/api
            // version 1.6. Часть плагинов (sentry_flutter и др.) явно
            // ставит 1.6 в своём build.gradle — принудительно поднимаем
            // до 1.8, иначе compileDebugKotlin падает с
            // «Language version 1.6 is no longer supported».
            languageVersion.set(org.jetbrains.kotlin.gradle.dsl.KotlinVersion.KOTLIN_1_8)
            apiVersion.set(org.jetbrains.kotlin.gradle.dsl.KotlinVersion.KOTLIN_1_8)
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
