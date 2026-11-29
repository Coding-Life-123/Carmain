package cuentas

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
)

// Almacén de backups en la nube por cuenta (M-2 fase Plus): un archivo
// JSON por cuenta bajo [rutaBase]. Escritura atómica y permisos 0600 —
// el backup contiene el historial completo del usuario (VIN, placa,
// costos): mismo trust model que el snapshot de taller (S-11).
type BackupStore struct {
	rutaBase string
}

// TamMaxBackupNube acota el tamaño del backup por cuenta (2 MB): el
// JSON de un garaje completo con años de historial cabe holgado, y un
// tope firme evita usar el disco como almacén arbitrario.
const TamMaxBackupNube = 2 << 20

func NewBackupStore(rutaBase string) *BackupStore {
	return &BackupStore{rutaBase: rutaBase}
}

// rutaPara valida el ID de cuenta (UUID) y resuelve su archivo — sin esto,
// un cuentaID malicioso con "../" escaparía del directorio.
func (b *BackupStore) rutaPara(cuentaID string) (string, error) {
	limpio := strings.TrimSpace(cuentaID)
	if limpio == "" || len(limpio) > 64 ||
		strings.ContainsAny(limpio, "/\\.") {
		return "", errors.New("id de cuenta inválido")
	}
	return filepath.Join(b.rutaBase, limpio+".json"), nil
}

// Guardar escribe el backup de la cuenta de forma atómica.
func (b *BackupStore) Guardar(cuentaID string, data []byte) error {
	ruta, err := b.rutaPara(cuentaID)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(b.rutaBase, 0o755); err != nil {
		return err
	}
	tmp := ruta + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, ruta)
}

// Leer retorna el backup de la cuenta (nil si no existe).
func (b *BackupStore) Leer(cuentaID string) ([]byte, error) {
	ruta, err := b.rutaPara(cuentaID)
	if err != nil {
		return nil, err
	}
	data, err := os.ReadFile(ruta)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	return data, err
}

// Eliminar borra el backup de la cuenta.
func (b *BackupStore) Eliminar(cuentaID string) error {
	ruta, err := b.rutaPara(cuentaID)
	if err != nil {
		return err
	}
	err = os.Remove(ruta)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	return err
}
