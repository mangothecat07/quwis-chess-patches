group = "app.noam"

patches {
    about {
        name = "Quwi's Chess Patches"
        description = "A fork of Quwi's Chess Patches for chess.com with the Stockfish analysis patch removed: Game Review on the Stockfish of your own computer, plus Great (!) and Brilliant (!!) moves."
        source = "https://github.com/mangothecat07/quwis-chess-patches"
        author = "ImNoammm, quwi26, mangothecat07"
        contact = "na"
        website = "https://github.com/mangothecat07/quwis-chess-patches"
        license = "GNU General Public License v3.0"
    }
}

kotlin {
    compilerOptions {
        freeCompilerArgs.add("-Xcontext-parameters")
    }
    // "Floating glass bottom bar" is not finished yet, so it stays out of the bundle (and out of
    // patches-list.json) until it is: a file in this source set would become a 28th patch.
    sourceSets["main"].kotlin.exclude("**/GlassBottomBarPatch.kt")
}

// Separate configuration so gson is available at runtime for the
// generatePatchesList task but never bundled into the APK.
val patchListGeneratorClasspath = configurations.create("patchListGeneratorClasspath")

dependencies {
    compileOnly(libs.gson)
    patchListGeneratorClasspath(libs.gson)
}

tasks {
    register<JavaExec>("generatePatchesList") {
        description = "Build patch with patch list"

        dependsOn(build)

        classpath = sourceSets["main"].runtimeClasspath + patchListGeneratorClasspath
        mainClass.set("util.PatchListGeneratorKt")
    }

    publish {
        dependsOn("generatePatchesList")
    }
}
