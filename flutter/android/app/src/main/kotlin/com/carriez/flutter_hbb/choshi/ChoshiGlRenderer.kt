package com.carriez.flutter_hbb.choshi

import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Surface
import io.flutter.view.TextureRegistry
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Owns the GL thread for one display.
 *
 * The decoder renders into [decoderSurface]'s SurfaceTexture. Every available
 * frame is sampled as an external texture, run through the Choshi shader and
 * drawn into Flutter's [TextureRegistry.SurfaceProducer] surface. Uniform
 * changes only update volatile fields read at draw time, so no parameter
 * change can block or rebuild the pipeline.
 */
internal class ChoshiGlRenderer(
    private val tag: String,
    private val producer: TextureRegistry.SurfaceProducer,
    private val params: () -> ChoshiShaderParams,
    private val widthHint: Int,
    private val heightHint: Int,
    private val onSize: (Int, Int) -> Unit,
    private val onFirstFrame: () -> Unit,
    private val onError: (String) -> Unit,
) {
    @Volatile
    private var decoderSurface: Surface? = null

    private val ready = CountDownLatch(1)

    @Volatile
    private var failure: String? = null

    private var thread: Thread? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var handler: Handler? = null

    @Volatile
    private var looper: Looper? = null

    @Volatile
    private var released = false

    private var egl: EglCore? = null
    private var textureId = 0
    private var surfaceTexture: SurfaceTexture? = null
    private var lastOutputSurface: Surface? = null
    private var program = 0
    private var vao = 0
    private var vbo = 0
    private var uTex = -1
    private var uTexMatrix = -1
    private var uTexel = -1
    private var uSharpness = -1
    private var uContrast = -1
    private var uBlackLevel = -1
    private var uGamma = -1
    private var uSaturation = -1

    private var videoWidth = widthHint.coerceAtLeast(1)
    private var videoHeight = heightHint.coerceAtLeast(1)
    private val texMatrix = FloatArray(16)
    private var firstFrameSent = false
    private var framePresented = false
    private var sizeKnown = false

    fun start(): Surface {
        val worker = Thread({ runGlLoop() }, "choshi-gl-$tag")
        thread = worker
        worker.start()
        if (!ready.await(5, TimeUnit.SECONDS)) {
            throw IllegalStateException("GL renderer did not initialize")
        }
        failure?.let { throw IllegalStateException(it) }
        return decoderSurface ?: throw IllegalStateException("decoder surface unavailable")
    }

    fun updateSize(width: Int, height: Int) {
        val w = width.coerceAtLeast(1)
        val h = height.coerceAtLeast(1)
        mainHandler.post {
            if (released) return@post
            try {
                producer.setSize(w, h)
            } catch (t: Throwable) {
                Log.w(tag, "producer size update failed", t)
                return@post
            }
            handler?.post {
                if (released) return@post
                videoWidth = w
                videoHeight = h
                sizeKnown = true
                surfaceTexture?.setDefaultBufferSize(w, h)
                egl?.destroyWindowSurface()
                lastOutputSurface = null
                onSize(w, h)
                if (framePresented && !firstFrameSent) {
                    firstFrameSent = true
                    onFirstFrame()
                }
            } ?: Log.w(tag, "size update before GL thread was ready")
        }
    }

    fun stop() {
        released = true
        val h = handler
        if (h != null) {
            h.post { looper?.quitSafely() }
        } else {
            ready.countDown()
        }
        val t = thread
        if (t != null && t !== Thread.currentThread()) {
            try {
                t.join(2000)
            } catch (e: InterruptedException) {
                Thread.currentThread().interrupt()
            }
        }
    }

    private fun runGlLoop() {
        try {
            Looper.prepare()
            val glLooper = Looper.myLooper() ?: throw IllegalStateException("no GL looper")
            looper = glLooper
            val glHandler = Handler(glLooper)
            handler = glHandler
            if (released) {
                ready.countDown()
                return
            }

            val core = EglCore()
            egl = core
            core.initialize()
            val initialOutput = producer.getSurface()
                ?: throw IllegalStateException("producer surface unavailable")
            if (!core.createWindowSurface(initialOutput)) {
                throw IllegalStateException("failed to create initial EGL window surface")
            }
            lastOutputSurface = initialOutput
            createProgram()

            textureId = createExternalTexture()
            val texture = SurfaceTexture(textureId)
            texture.setDefaultBufferSize(videoWidth, videoHeight)
            texture.setOnFrameAvailableListener({ drawFrame() }, glHandler)
            surfaceTexture = texture
            decoderSurface = Surface(texture)

            ready.countDown()
            Looper.loop()
        } catch (t: Throwable) {
            failure = t.message ?: t.javaClass.simpleName
            Log.e(tag, "GL pipeline failed", t)
            ready.countDown()
            onError(failure ?: "GL pipeline failed")
        } finally {
            releaseGlResources()
        }
    }

    private fun drawFrame() {
        if (released) return
        val texture = surfaceTexture ?: return
        val core = egl ?: return
        val output = producer.getSurface()
        if (output == null || !output.isValid) return

        if (output !== lastOutputSurface) {
            core.destroyWindowSurface()
            lastOutputSurface = output
            if (!core.createWindowSurface(output)) {
                lastOutputSurface = null
                Log.w(tag, "failed to create EGL window surface")
                return
            }
        }

        try {
            texture.updateTexImage()
            texture.getTransformMatrix(texMatrix)
        } catch (e: RuntimeException) {
            Log.w(tag, "updateTexImage failed: ${e.message}")
            return
        }

        val shaderParams = params().sanitized()
        GLES30.glViewport(0, 0, videoWidth, videoHeight)
        GLES30.glClearColor(0.0f, 0.0f, 0.0f, 1.0f)
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT)
        GLES30.glUseProgram(program)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textureId)
        GLES30.glUniform1i(uTex, 0)
        GLES30.glUniformMatrix4fv(uTexMatrix, 1, false, texMatrix, 0)
        GLES30.glUniform2f(uTexel, 1.0f / videoWidth, 1.0f / videoHeight)
        GLES30.glUniform1f(uSharpness, shaderParams.sharpness)
        GLES30.glUniform1f(uContrast, shaderParams.contrast)
        GLES30.glUniform1f(uBlackLevel, shaderParams.blackLevel)
        GLES30.glUniform1f(uGamma, shaderParams.gamma)
        GLES30.glUniform1f(uSaturation, shaderParams.saturation)
        GLES30.glBindVertexArray(vao)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        GLES30.glBindVertexArray(0)

        EGLExt.eglPresentationTimeANDROID(core.display, core.window, System.nanoTime())
        if (!EGL14.eglSwapBuffers(core.display, core.window)) {
            Log.w(tag, "eglSwapBuffers failed: 0x${Integer.toHexString(EGL14.eglGetError())}")
            core.destroyWindowSurface()
            lastOutputSurface = null
            return
        }
        producer.scheduleFrame()
        framePresented = true
        if (!firstFrameSent && sizeKnown) {
            firstFrameSent = true
            onFirstFrame()
        }
    }

    private fun createProgram() {
        val vertex = compileShader(GLES30.GL_VERTEX_SHADER, VERTEX_SHADER)
        val fragment = compileShader(GLES30.GL_FRAGMENT_SHADER, FRAGMENT_SHADER)
        val p = GLES30.glCreateProgram()
        GLES30.glAttachShader(p, vertex)
        GLES30.glAttachShader(p, fragment)
        GLES30.glBindAttribLocation(p, 0, "aPosition")
        GLES30.glBindAttribLocation(p, 1, "aTexCoord")
        GLES30.glLinkProgram(p)
        val status = IntArray(1)
        GLES30.glGetProgramiv(p, GLES30.GL_LINK_STATUS, status, 0)
        GLES30.glDeleteShader(vertex)
        GLES30.glDeleteShader(fragment)
        if (status[0] == 0) {
            val log = GLES30.glGetProgramInfoLog(p)
            GLES30.glDeleteProgram(p)
            throw IllegalStateException("shader link failed: $log")
        }
        program = p

        uTex = GLES30.glGetUniformLocation(p, "uTex")
        uTexMatrix = GLES30.glGetUniformLocation(p, "uTexMatrix")
        uTexel = GLES30.glGetUniformLocation(p, "uTexel")
        uSharpness = GLES30.glGetUniformLocation(p, "uSharpness")
        uContrast = GLES30.glGetUniformLocation(p, "uContrast")
        uBlackLevel = GLES30.glGetUniformLocation(p, "uBlackLevel")
        uGamma = GLES30.glGetUniformLocation(p, "uGamma")
        uSaturation = GLES30.glGetUniformLocation(p, "uSaturation")

        val vertices = floatArrayOf(
            -1.0f, -1.0f, 0.0f, 0.0f,
            1.0f, -1.0f, 1.0f, 0.0f,
            -1.0f, 1.0f, 0.0f, 1.0f,
            1.0f, 1.0f, 1.0f, 1.0f,
        )
        val vaoIds = IntArray(1)
        GLES30.glGenVertexArrays(1, vaoIds, 0)
        vao = vaoIds[0]
        GLES30.glBindVertexArray(vao)
        val vboIds = IntArray(1)
        GLES30.glGenBuffers(1, vboIds, 0)
        vbo = vboIds[0]
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, vbo)
        val buffer = java.nio.ByteBuffer.allocateDirect(vertices.size * 4)
            .order(java.nio.ByteOrder.nativeOrder())
            .asFloatBuffer()
            .put(vertices)
        buffer.position(0)
        GLES30.glBufferData(
            GLES30.GL_ARRAY_BUFFER,
            vertices.size * 4,
            buffer,
            GLES30.GL_STATIC_DRAW,
        )
        GLES30.glEnableVertexAttribArray(0)
        GLES30.glVertexAttribPointer(0, 2, GLES30.GL_FLOAT, false, 16, 0)
        GLES30.glEnableVertexAttribArray(1)
        GLES30.glVertexAttribPointer(1, 2, GLES30.GL_FLOAT, false, 16, 8)
        GLES30.glBindVertexArray(0)
    }

    private fun compileShader(type: Int, source: String): Int {
        val shader = GLES30.glCreateShader(type)
        GLES30.glShaderSource(shader, source)
        GLES30.glCompileShader(shader)
        val status = IntArray(1)
        GLES30.glGetShaderiv(shader, GLES30.GL_COMPILE_STATUS, status, 0)
        if (status[0] == 0) {
            val log = GLES30.glGetShaderInfoLog(shader)
            GLES30.glDeleteShader(shader)
            throw IllegalStateException("shader compile failed: $log")
        }
        return shader
    }

    private fun createExternalTexture(): Int {
        val ids = IntArray(1)
        GLES30.glGenTextures(1, ids, 0)
        val id = ids[0]
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, id)
        GLES30.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES30.GL_TEXTURE_MIN_FILTER,
            GLES30.GL_LINEAR,
        )
        GLES30.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES30.GL_TEXTURE_MAG_FILTER,
            GLES30.GL_LINEAR,
        )
        GLES30.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES30.GL_TEXTURE_WRAP_S,
            GLES30.GL_CLAMP_TO_EDGE,
        )
        GLES30.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES30.GL_TEXTURE_WRAP_T,
            GLES30.GL_CLAMP_TO_EDGE,
        )
        return id
    }

    private fun releaseGlResources() {
        val core = egl
        if (core != null) {
            try {
                surfaceTexture?.setOnFrameAvailableListener(null)
                surfaceTexture?.release()
            } catch (t: Throwable) {
                Log.w(tag, "SurfaceTexture release failed", t)
            }
            surfaceTexture = null
            try {
                decoderSurface?.release()
            } catch (t: Throwable) {
                Log.w(tag, "decoder Surface release failed", t)
            }
            decoderSurface = null
            try {
                if (textureId != 0) {
                    GLES30.glDeleteTextures(1, intArrayOf(textureId), 0)
                    textureId = 0
                }
                if (program != 0) {
                    GLES30.glDeleteProgram(program)
                    program = 0
                }
                if (vbo != 0) {
                    GLES30.glDeleteBuffers(1, intArrayOf(vbo), 0)
                    vbo = 0
                }
                if (vao != 0) {
                    GLES30.glDeleteVertexArrays(1, intArrayOf(vao), 0)
                    vao = 0
                }
            } catch (t: Throwable) {
                Log.w(tag, "GL resource cleanup failed", t)
            }
            core.release()
            egl = null
        }
        handler = null
        looper = null
    }

    private class EglCore {
        var display: EGLDisplay = EGL14.EGL_NO_DISPLAY
        private var context: EGLContext = EGL14.EGL_NO_CONTEXT
        private var config: EGLConfig? = null
        private var initialized = false
        var window: EGLSurface = EGL14.EGL_NO_SURFACE
            private set

        fun initialize() {
            display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            if (display == EGL14.EGL_NO_DISPLAY) {
                throw IllegalStateException("eglGetDisplay failed")
            }
            val version = IntArray(2)
            if (!EGL14.eglInitialize(display, version, 0, version, 1)) {
                throw IllegalStateException("eglInitialize failed: 0x${Integer.toHexString(EGL14.eglGetError())}")
            }
            initialized = true

            config = chooseConfig(EGL_OPENGL_ES3_BIT)
                ?: chooseConfig(EGL_OPENGL_ES2_BIT)
                ?: throw IllegalStateException("eglChooseConfig failed")
            val chosenConfig = config
                ?: throw IllegalStateException("eglChooseConfig returned no config")

            val contextAttribs = intArrayOf(
                EGL14.EGL_CONTEXT_CLIENT_VERSION, 3,
                EGL14.EGL_NONE,
            )
            context = EGL14.eglCreateContext(
                display,
                chosenConfig,
                EGL14.EGL_NO_CONTEXT,
                contextAttribs,
                0,
            )
            if (context == EGL14.EGL_NO_CONTEXT) {
                throw IllegalStateException("eglCreateContext failed: 0x${Integer.toHexString(EGL14.eglGetError())}")
            }
            window = EGL14.EGL_NO_SURFACE
        }

        private fun chooseConfig(renderableType: Int): EGLConfig? {
            val attribs = intArrayOf(
                EGL14.EGL_RENDERABLE_TYPE, renderableType,
                EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
                EGL14.EGL_RED_SIZE, 8,
                EGL14.EGL_GREEN_SIZE, 8,
                EGL14.EGL_BLUE_SIZE, 8,
                EGL14.EGL_ALPHA_SIZE, 8,
                EGL14.EGL_DEPTH_SIZE, 0,
                EGL14.EGL_STENCIL_SIZE, 0,
                EGL14.EGL_NONE,
            )
            val configs = arrayOfNulls<EGLConfig>(1)
            val count = IntArray(1)
            if (!EGL14.eglChooseConfig(display, attribs, 0, configs, 0, 1, count, 0) ||
                count[0] == 0
            ) {
                return null
            }
            return configs[0]
        }

        fun createWindowSurface(surface: Surface): Boolean {
            val cfg = config ?: return false
            destroyWindowSurface()
            window = EGL14.eglCreateWindowSurface(
                display,
                cfg,
                surface,
                intArrayOf(EGL14.EGL_NONE),
                0,
            )
            if (window == EGL14.EGL_NO_SURFACE) return false
            return EGL14.eglMakeCurrent(display, window, window, context)
        }

        fun destroyWindowSurface() {
            if (window != EGL14.EGL_NO_SURFACE) {
                EGL14.eglMakeCurrent(
                    display,
                    EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_CONTEXT,
                )
                EGL14.eglDestroySurface(display, window)
                window = EGL14.EGL_NO_SURFACE
            }
        }

        fun release() {
            if (!initialized) {
                display = EGL14.EGL_NO_DISPLAY
                return
            }
            destroyWindowSurface()
            if (display != EGL14.EGL_NO_DISPLAY) {
                EGL14.eglMakeCurrent(
                    display,
                    EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_CONTEXT,
                )
                if (context != EGL14.EGL_NO_CONTEXT) {
                    EGL14.eglDestroyContext(display, context)
                    context = EGL14.EGL_NO_CONTEXT
                }
                EGL14.eglTerminate(display)
                display = EGL14.EGL_NO_DISPLAY
            }
            initialized = false
            config = null
        }

        private companion object {
            const val EGL_OPENGL_ES2_BIT = 0x0004
            const val EGL_OPENGL_ES3_BIT = 0x0040
        }
    }

    private companion object {
        const val TAG = "ChoshiGl"

        val VERTEX_SHADER = """
            #version 300 es
            uniform mat4 uTexMatrix;
            in vec2 aPosition;
            in vec2 aTexCoord;
            out vec2 vTexCoord;
            void main() {
                vTexCoord = (uTexMatrix * vec4(aTexCoord, 0.0, 1.0)).xy;
                gl_Position = vec4(aPosition, 0.0, 1.0);
            }
        """.trimIndent()

        val FRAGMENT_SHADER = """
            #version 300 es
            #extension GL_OES_EGL_image_external_essl3 : require
            precision highp float;

            uniform samplerExternalOES uTex;
            uniform vec2 uTexel;
            uniform float uSharpness;
            uniform float uContrast;
            uniform float uBlackLevel;
            uniform float uGamma;
            uniform float uSaturation;

            in vec2 vTexCoord;
            out vec4 fragColor;

            const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);

            vec3 fetch(vec2 uv) {
                return texture(uTex, uv).rgb;
            }

            // FidelityFX CAS, sharpen-only 3x3 form with better diagonals.
            vec3 contrastAdaptiveSharpen(vec2 uv) {
                vec2 t = uTexel;
                vec3 a = fetch(uv + vec2(-1.0, -1.0) * t);
                vec3 b = fetch(uv + vec2( 0.0, -1.0) * t);
                vec3 c = fetch(uv + vec2( 1.0, -1.0) * t);
                vec3 d = fetch(uv + vec2(-1.0,  0.0) * t);
                vec3 e = fetch(uv);
                vec3 f = fetch(uv + vec2( 1.0,  0.0) * t);
                vec3 g = fetch(uv + vec2(-1.0,  1.0) * t);
                vec3 h = fetch(uv + vec2( 0.0,  1.0) * t);
                vec3 i = fetch(uv + vec2( 1.0,  1.0) * t);

                vec3 mnCross = min(min(d, e), min(f, min(b, h)));
                vec3 mxCross = max(max(d, e), max(f, max(b, h)));
                vec3 mn = min(mnCross, min(min(a, c), min(g, i)));
                vec3 mx = max(mxCross, max(max(a, c), max(g, i)));

                vec3 amp = clamp(
                    min(mn, vec3(2.0) - mx) / max(mx, vec3(0.00001)),
                    0.0,
                    1.0
                );
                amp = sqrt(amp);

                float peak = -0.2 * clamp(uSharpness, 0.0, 1.0);
                vec3 w = amp * peak;
                return clamp(
                    (b * w + d * w + f * w + h * w + e) / (vec3(1.0) + 4.0 * w),
                    0.0,
                    1.0
                );
            }

            void main() {
                vec3 color = contrastAdaptiveSharpen(vTexCoord);

                float floorLevel = clamp(uBlackLevel, 0.0, 0.15);
                color = clamp(
                    (color - floorLevel) / max(1.0 - floorLevel, 0.001),
                    0.0,
                    1.0
                );

                color = clamp(
                    (color - 0.5) * clamp(uContrast, 0.5, 1.5) + 0.5,
                    0.0,
                    1.0
                );

                color = pow(color, vec3(1.0 / clamp(uGamma, 0.7, 1.4)));

                float luma = dot(color, LUMA);
                color = mix(vec3(luma), color, clamp(uSaturation, 0.0, 1.5));

                fragColor = vec4(clamp(color, 0.0, 1.0), 1.0);
            }
        """.trimIndent()
    }
}
