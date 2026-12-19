@file:JvmName("TypeInfoKt")

package uy.kohesive.injekt.api

import java.lang.reflect.ParameterizedType
import java.lang.reflect.Type
import kotlin.reflect.KClass

interface TypeReference<T> {
    val type: Type
}

abstract class FullTypeReference<T> protected constructor() : TypeReference<T> {
    override val type: Type = javaClass.genericSuperclass.let { superClass ->
        if (superClass is Class<*>) {
            throw IllegalArgumentException(
                "FullTypeReference constructed without actual type information",
            )
        }
        (superClass as ParameterizedType).actualTypeArguments[0]
    }
}

fun Type.erasedType(): Class<Any> {
    @Suppress("UNCHECKED_CAST")
    return when (this) {
        is Class<*> -> this as Class<Any>
        is ParameterizedType -> rawType.erasedType()
        else -> Any::class.java
    }
}

fun Type.getKotlinClass(): KClass<Any> = erasedType().kotlin

inline fun <reified T : Any> typeRef(): FullTypeReference<T> =
    object : FullTypeReference<T>() {}

inline fun <reified T : Any> fullType(): FullTypeReference<T> =
    object : FullTypeReference<T>() {}
