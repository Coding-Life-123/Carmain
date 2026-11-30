allprojects {
    repositories {
        google()
        mavenCentral()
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
}
subprojects {
    project.evaluationDependsOn(":app")
}

// Alinea compileSdk (>= 37) y target JVM de Kotlin/Java en plugins antiguos (ej. file_picker)
// para compatibilidad con AGP 9.1 / Kotlin 2.x y flutter_local_notifications.
subprojects {
    if (name != "app") {
        plugins.withId("com.android.library") {
            extensions.configure<com.android.build.api.variant.LibraryAndroidComponentsExtension> {
                finalizeDsl { ext ->
                    if ((ext.compileSdk ?: 0) < 37) {
                        ext.compileSdk = 37
                    }
                }
            }
        }
        plugins.withId("org.jetbrains.kotlin.android") {
            afterEvaluate {
                val compat = tasks.withType(JavaCompile::class.java)
                    .firstOrNull()
                    ?.targetCompatibility
                if (compat != null) {
                    val target = if (compat == "8") "1.8" else compat
                    tasks.withType(org.jetbrains.kotlin.gradle.tasks.KotlinCompile::class.java)
                        .configureEach {
                            compilerOptions.jvmTarget.set(
                                org.jetbrains.kotlin.gradle.dsl.JvmTarget.fromTarget(target)
                            )
                        }
                }
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
