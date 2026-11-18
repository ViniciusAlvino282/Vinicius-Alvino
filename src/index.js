// Arquivo legado mantido para evitar execucao acidental da implementacao antiga.
// O worker oficial e src/worker.js, executado por "npm run worker".

console.error(
  'Este ponto de entrada foi descontinuado. Utilize "npm run worker" para iniciar o worker atual.'
)

process.exitCode = 1
