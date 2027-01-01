package org.rellm.core.feed

import rellm.ServerConfigurationOuterClass.ServerFailure
import rellm.ServerConfigurationOuterClass.ServerFailureKind
import rellm.ServerConfigurationOuterClass.ServerFailureSource
import kotlin.test.Test
import kotlin.test.assertEquals

/** The same cases as the web app's `ServerStatusTabTests` and iOS's `ServerFailuresTests`. */
class ServerFailuresTests {
    private fun item(block: ServerFailure.Builder.() -> Unit) = ServerFailureItem.of(ServerFailure.newBuilder().apply(block).build())

    @Test fun aFailureIsTitledByWhereItCameFrom() {
        val titles = listOf(
            ServerFailureSource.SERVER_FAILURE_RPC to "GetPosts",
            ServerFailureSource.SERVER_FAILURE_WEB to "GET /posts",
            ServerFailureSource.SERVER_FAILURE_BACKGROUND_JOB to "sync_sources",
            ServerFailureSource.SERVER_FAILURE_SERVER_TASK to "",
            ServerFailureSource.SERVER_FAILURE_SOURCE_UNKNOWN to "",
        ).map { (from, what) -> item { source = from; component = what }.title }
        assertEquals(listOf("API: GetPosts", "Website: GET /posts", "Background Job: sync_sources", "Server Task", "Server"), titles)
    }

    @Test fun panicsAreToldFromErrorsAndCounted() {
        val panic = item { kind = ServerFailureKind.SERVER_FAILURE_PANIC; occurrences = 1 }
        assertEquals(listOf("Panic", "Once"), listOf(panic.kindLabel, panic.occurrencesLabel))
        val error = item { kind = ServerFailureKind.SERVER_FAILURE_ERROR; occurrences = 2 }
        assertEquals(listOf("Error", "2 times"), listOf(error.kindLabel, error.occurrencesLabel))
    }
}
