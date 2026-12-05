<script setup lang="ts">
import { RouterLink, RouterView } from 'vue-router'
</script>

<template>
  <div class="app-shell">
    <header class="app-header">
      <div class="brand-block">
        <span class="brand-name">MotoERP</span>
        <span class="brand-caption">阶段 1 · 最小运行骨架</span>
      </div>
      <nav class="app-nav" aria-label="主导航">
        <RouterLink to="/">系统状态</RouterLink>
        <RouterLink to="/demos">中间件学习演示</RouterLink>
      </nav>
    </header>

    <main class="app-main">
      <RouterView />
    </main>

    <footer class="app-footer">
      <span>Vue 3 + TypeScript + Vite</span>
      <span>生产构建由 Nginx 托管，API 同源转发</span>
    </footer>
  </div>
</template>
