"""Pruebas de hablar.limpiar: offline, sin red ni voz.

    python prueba-hablar.py
"""

import unittest

from hablar import MAX_CHARS, limpiar


class PruebaLimpiar(unittest.TestCase):
    def test_quita_marcador_enviar(self):
        self.assertEqual(limpiar("Listo <<<ENVIAR:C:\\x\\a.pdf>>> ya"), "Listo ya")

    def test_quita_pie_de_esfuerzo(self):
        self.assertEqual(limpiar("Hecho.\n\n-- 3 pasos - 12 s"), "Hecho.")

    def test_omite_bloques_de_codigo(self):
        self.assertEqual(limpiar("Mira:\n```\nrm -rf x\n```\nfin"), "Mira:\n (codigo omitido) \nfin")

    def test_quita_markdown_y_backticks(self):
        self.assertEqual(limpiar("# **Hola** `x` _y_"), "Hola x y")

    def test_urls_se_dicen_como_enlace(self):
        self.assertEqual(limpiar("ve a https://ejemplo.com/a?b=1 ahora"), "ve a un enlace ahora")

    def test_recorta_textos_largos(self):
        t = limpiar("palabra " * 2000)
        self.assertLessEqual(len(t), MAX_CHARS + len(". Y sigue en el texto."))
        self.assertTrue(t.endswith(". Y sigue en el texto."))

    def test_vacio_queda_vacio(self):
        self.assertEqual(limpiar("<<<ENVIAR:a>>>\n\n"), "")


if __name__ == "__main__":
    unittest.main()
