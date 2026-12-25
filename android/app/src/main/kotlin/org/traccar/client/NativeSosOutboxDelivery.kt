package org.traccar.client

import java.util.concurrent.CancellationException

object NativeSosOutboxDelivery {
    suspend fun deliverPending(
        store: NativeSosEventStore,
        send: suspend (NativeSosEvent) -> Boolean,
        onDelivered: (NativeSosEvent) -> Unit = {}
    ): Boolean {
        for (event in store.pendingDelivery()) {
            val accepted = try {
                send(event)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                false
            }
            if (!accepted || !store.markDelivered(event.id)) return false
            onDelivered(event.copy(delivered = true))
        }
        return true
    }
}
