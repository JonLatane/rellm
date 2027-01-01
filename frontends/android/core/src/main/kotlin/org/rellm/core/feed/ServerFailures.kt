package org.rellm.core.feed

import rellm.ServerConfigurationOuterClass.ServerFailure
import rellm.ServerConfigurationOuterClass.ServerFailureKind
import rellm.ServerConfigurationOuterClass.ServerFailureSource
import java.time.Instant

/**
 * A panic or error a server recorded (`GetServerFailures`), for its admins: the web app's Server Information page's Status tab
 * (`ServerStatusTab.elm`, whose words these are) and iOS's `ServerFailureItem`.
 */
data class ServerFailureItem(
    val id: String,
    val isPanic: Boolean,
    /** Where it failed: "Website: GET /posts", "Background Job: sync_sources". */
    val title: String,
    val message: String,
    val occurrences: Long,
    val firstAt: Instant?,
    val lastAt: Instant?,
    /** In the server's code, as `file:line`; may be empty. */
    val location: String,
    val serverVersion: String,
) {
    val kindLabel: String get() = if (isPanic) "Panic" else "Error"
    val occurrencesLabel: String get() = if (occurrences == 1L) "Once" else "$occurrences times"

    companion object {
        fun of(failure: ServerFailure): ServerFailureItem {
            val source = label(failure.source)
            return ServerFailureItem(
                id = failure.id,
                isPanic = failure.kind == ServerFailureKind.SERVER_FAILURE_PANIC,
                title = if (failure.component.isEmpty()) source else "$source: ${failure.component}",
                message = failure.message,
                occurrences = failure.occurrences,
                firstAt = if (failure.hasFirstAt()) failure.firstAt.toInstant() else null,
                lastAt = if (failure.hasLastAt()) failure.lastAt.toInstant() else null,
                location = failure.location,
                serverVersion = failure.serverVersion,
            )
        }

        private fun label(source: ServerFailureSource): String = when (source) {
            ServerFailureSource.SERVER_FAILURE_RPC -> "API"
            ServerFailureSource.SERVER_FAILURE_WEB -> "Website"
            ServerFailureSource.SERVER_FAILURE_BACKGROUND_JOB -> "Background Job"
            ServerFailureSource.SERVER_FAILURE_SERVER_TASK -> "Server Task"
            else -> "Server"
        }
    }
}

/** The most recently seen first; [hasMore]: the server has more than it sent. */
data class ServerFailuresListing(val failures: List<ServerFailureItem>, val hasMore: Boolean)
