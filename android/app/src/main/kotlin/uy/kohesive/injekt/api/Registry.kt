@file:JvmName("RegistryKt")

package uy.kohesive.injekt.api

import java.lang.reflect.Type
import java.util.concurrent.ConcurrentHashMap

interface InjektRegistry {
    fun <T : Any> hasFactory(forType: TypeReference<T>): Boolean
}

interface InjektRegistrar : InjektRegistry, InjektFactory

inline fun <reified T : Any> InjektRegistry.hasFactory(): Boolean =
    hasFactory(fullType<T>())

/**
 * Lightweight, thread-safe in-memory DI registrar supplying core Android &
 * Mihon runtime singletons (Application, NetworkHelper, Json, ProtoBuf, etc.)
 * to dynamically loaded Mihon extensions.
 */
class SimpleInjektRegistrar : InjektRegistrar {
    private val factories = ConcurrentHashMap<Type, () -> Any>()
    private val keyedFactories = ConcurrentHashMap<Pair<Type, Any>, () -> Any>()

    fun <T : Any> addSingleton(type: Type, instance: T) {
        factories[type] = { instance }
    }

    inline fun <reified T : Any> addSingleton(instance: T) {
        addSingleton(fullType<T>().type, instance)
    }

    fun <T : Any> addSingletonFactory(type: Type, factory: () -> T) {
        val lazyVal = lazy(LazyThreadSafetyMode.SYNCHRONIZED, factory)
        factories[type] = { lazyVal.value }
    }

    inline fun <reified T : Any> addSingletonFactory(noinline factory: () -> T) {
        addSingletonFactory(fullType<T>().type, factory)
    }

    fun <T : Any, K : Any> addKeyedSingleton(type: Type, key: K, instance: T) {
        keyedFactories[type to key] = { instance }
    }

    private fun lookupFactory(forType: Type): (() -> Any)? {
        factories[forType]?.let { return it }
        val erased = forType.erasedType()
        factories[erased]?.let { return it }
        // Fallback: find a registered subtype assignable to the requested type
        for ((registeredType, provider) in factories) {
            if (erased.isAssignableFrom(registeredType.erasedType())) {
                return provider
            }
        }
        return null
    }

    override fun <T : Any> hasFactory(forType: TypeReference<T>): Boolean =
        lookupFactory(forType.type) != null

    @Suppress("UNCHECKED_CAST")
    override fun <R : Any> getInstance(forType: Type): R {
        val provider = lookupFactory(forType)
            ?: throw IllegalStateException("No Injekt factory registered for type: $forType")
        return provider.invoke() as R
    }

    override fun <R : Any> getInstanceOrElse(forType: Type, default: R): R =
        getInstanceOrNull(forType) ?: default

    override fun <R : Any> getInstanceOrElse(forType: Type, default: () -> R): R =
        getInstanceOrNull(forType) ?: default()

    @Suppress("UNCHECKED_CAST")
    override fun <R : Any> getInstanceOrNull(forType: Type): R? =
        lookupFactory(forType)?.invoke() as? R

    @Suppress("UNCHECKED_CAST")
    override fun <R : Any, K : Any> getKeyedInstance(forType: Type, key: K): R {
        val provider = keyedFactories[forType to key]
            ?: keyedFactories[forType.erasedType() to key]
            ?: throw IllegalStateException("No keyed Injekt factory registered for $forType / $key")
        return provider.invoke() as R
    }

    override fun <R : Any, K : Any> getKeyedInstanceOrElse(
        forType: Type,
        key: K,
        default: R,
    ): R = getKeyedInstanceOrNull(forType, key) ?: default

    override fun <R : Any, K : Any> getKeyedInstanceOrElse(
        forType: Type,
        key: K,
        default: () -> R,
    ): R = getKeyedInstanceOrNull(forType, key) ?: default()

    @Suppress("UNCHECKED_CAST")
    override fun <R : Any, K : Any> getKeyedInstanceOrNull(forType: Type, key: K): R? =
        (keyedFactories[forType to key] ?: keyedFactories[forType.erasedType() to key])
            ?.invoke() as? R
}
