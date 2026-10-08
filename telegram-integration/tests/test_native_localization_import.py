import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[1] / 'scripts/import_native_localizations.py'
SPEC = importlib.util.spec_from_file_location('native_localization_import', SCRIPT)
importer = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(importer)


class NativeLocalizationFormatTests(unittest.TestCase):
    def test_literal_percentage_prose_does_not_force_english_fallback(self):
        self.assertEqual(importer.format_arguments('50% of the revenue'),
                         importer.format_arguments('٥٠٪ من العائدات'))
        self.assertEqual(importer.format_arguments("%@'s call is 100% secure."),
                         importer.format_arguments('Звонок %@ защищён на 100%.'))

    def test_positional_reordering_and_repetition_preserve_arguments(self):
        self.assertEqual(importer.format_arguments('%@ has %d messages'),
                         importer.format_arguments('%2$d messages for %1$@ (%1$@)'))

    def test_implicit_position_advances_for_each_explicit_match(self):
        self.assertEqual(importer.format_arguments('%3$@ %@ %d'),
                         {2: {'@', 'd'}, 1: {'@'}})

    def test_percent_escape_is_not_preprocessed_by_native_formatter(self):
        self.assertEqual(importer.format_arguments('%%@ / %%2$d'),
                         {0: {'@'}, 1: {'d'}})

    def test_printf_flags_and_modifiers_are_literal_to_native_formatter(self):
        self.assertEqual(importer.format_arguments('% d %.2f %ld %02d'), {})
        self.assertEqual(importer.format_arguments('%f'), {0: {'f'}})

    def test_missing_extra_changed_and_out_of_range_arguments_are_rejected(self):
        source = importer.format_arguments('%@ %d')
        for translation in ('%@', '%@ %d %@', '%@ %@', '%1$@ %3$d', '%0$@ %2$d'):
            with self.subTest(translation=translation):
                self.assertNotEqual(source, importer.format_arguments(translation))

    def test_conflicting_repeat_cannot_overwrite_a_type_mismatch(self):
        self.assertNotEqual(importer.format_arguments('%@'),
                            importer.format_arguments('%1$d %1$@'))


class OfflineLocalizationImportTests(unittest.TestCase):
    def test_offline_fetch_reuses_cached_file_without_network(self):
        with tempfile.TemporaryDirectory() as directory:
            cached = Path(directory) / 'ru.strings'
            cached.write_text('cached export')
            with patch.object(importer.subprocess, 'run') as run:
                self.assertEqual(importer.fetch('https://example.invalid/export', cached, offline=True), cached)
                run.assert_not_called()

    def test_offline_missing_export_does_not_request_network(self):
        with tempfile.TemporaryDirectory() as directory:
            missing = Path(directory) / 'missing.strings'
            with patch.object(importer.subprocess, 'run') as run:
                with self.assertRaisesRegex(FileNotFoundError, 'missing.strings'):
                    importer.fetch('https://example.invalid/export', missing, offline=True)
                run.assert_not_called()
            self.assertFalse(missing.exists())


if __name__ == '__main__':
    unittest.main()
