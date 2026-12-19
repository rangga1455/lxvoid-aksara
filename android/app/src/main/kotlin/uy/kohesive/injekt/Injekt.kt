@file:JvmName("InjektKt")

package uy.kohesive.injekt

import uy.kohesive.injekt.api.InjektScope
import uy.kohesive.injekt.api.SimpleInjektRegistrar
import uy.kohesive.injekt.api.get

@Volatile
var Injekt: InjektScope = InjektScope(SimpleInjektRegistrar())

inline fun <reified T : Any> injectLazy(): Lazy<T> = lazy { Injekt.get() }

inline fun <reified T : Any> injectValue(): Lazy<T> = lazyOf(Injekt.get())

inline fun <reified T : Any> injectLazy(key: Any): Lazy<T> = lazy { Injekt.get(key) }

inline fun <reified T : Any> injectValue(key: Any): Lazy<T> = lazyOf(Injekt.get(key))
