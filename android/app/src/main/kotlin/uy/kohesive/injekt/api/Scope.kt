package uy.kohesive.injekt.api

open class InjektScope(val registrar: InjektRegistrar) : InjektRegistrar by registrar {
    inline fun <reified T : Any> injectLazy(): Lazy<T> = lazy { get() }
    inline fun <reified T : Any> injectValue(): Lazy<T> = lazyOf(get())
    inline fun <reified T : Any> injectLazy(key: Any): Lazy<T> = lazy { get(key) }
    inline fun <reified T : Any> injectValue(key: Any): Lazy<T> = lazyOf(get(key))
}
