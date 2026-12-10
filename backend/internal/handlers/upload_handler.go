package handlers

import (
	"context"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/cloudinary/cloudinary-go/v2"
	"github.com/cloudinary/cloudinary-go/v2/api/uploader"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rs/zerolog/log"
	"github.com/somboro08/flex-api/internal/config"
	"github.com/somboro08/flex-api/pkg/response"
)

const (
	maxUploadFiles       = 10
	maxUploadFileSize    = 10 << 20 // 10 MiB per file
	maxUploadRequestSize = 60 << 20 // 60 MiB per multipart request
)

// allowedUploadTypes maps a sniffed MIME type to the canonical extension used
// on disk. The client-declared filename extension is never trusted: the bytes
// determine both the accepted type and the stored extension.
var allowedUploadTypes = map[string]string{
	"image/jpeg":      ".jpg",
	"image/png":       ".png",
	"image/gif":       ".gif",
	"image/webp":      ".webp",
	"application/pdf": ".pdf",
}

type UploadHandler struct {
	uploadDir string
	cld       *cloudinary.Cloudinary
}

func NewUploadHandler(uploadDir string, cldCfg config.CloudinaryConfig) *UploadHandler {
	if uploadDir == "" {
		uploadDir = "./uploads"
	}
	_ = os.MkdirAll(uploadDir, 0755)

	var cld *cloudinary.Cloudinary
	if cldCfg.CloudName != "" && cldCfg.APIKey != "" && cldCfg.APISecret != "" {
		c, err := cloudinary.NewFromParams(cldCfg.CloudName, cldCfg.APIKey, cldCfg.APISecret)
		if err == nil {
			cld = c
			log.Info().Str("cloud_name", cldCfg.CloudName).Msg("Cloudinary SDK initialisé avec succès")
		} else {
			log.Error().Err(err).Msg("Erreur d'initialisation de Cloudinary")
		}
	} else {
		log.Warn().Msg("Cloudinary non configuré, stockage local activé")
	}

	return &UploadHandler{
		uploadDir: uploadDir,
		cld:       cld,
	}
}

// Upload traite le téléversement d'images/fichiers vers Cloudinary (ou fallback local).
// The route is authenticated and rate-limited; only real images/PDF files are
// accepted, whatever extension the client sends.
func (h *UploadHandler) Upload(c *gin.Context) {
	// Hard cap the whole request before it is parsed into memory/temp files.
	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, maxUploadRequestSize)

	form, err := c.MultipartForm()
	if err != nil {
		response.BadRequest(c, "Formulaire multipart invalide ou trop volumineux")
		return
	}

	files := form.File["files"]
	if len(files) == 0 {
		if singleFile, err := c.FormFile("file"); err == nil {
			files = []*multipart.FileHeader{singleFile}
		} else if photoFile, err := c.FormFile("photo"); err == nil {
			files = []*multipart.FileHeader{photoFile}
		}
	}

	if len(files) == 0 {
		response.BadRequest(c, "Aucun fichier fourni")
		return
	}
	if len(files) > maxUploadFiles {
		response.BadRequest(c, fmt.Sprintf("Trop de fichiers (maximum %d)", maxUploadFiles))
		return
	}

	// Validate every file before saving any of them, so a bad batch never
	// leaves partially uploaded content behind.
	canonicalExts := make([]string, len(files))
	for i, file := range files {
		if file.Size <= 0 {
			response.BadRequest(c, "Fichier vide")
			return
		}
		if file.Size > maxUploadFileSize {
			response.BadRequest(c, fmt.Sprintf("Le fichier %s dépasse la taille maximale (10 Mo)", filepath.Base(file.Filename)))
			return
		}
		ext, err := detectedExtension(file)
		if err != nil {
			response.BadRequest(c, fmt.Sprintf("Fichier refusé: %v", err))
			return
		}
		canonicalExts[i] = ext
	}

	fileURLs := make([]string, 0, len(files))
	for i, file := range files {
		ext := canonicalExts[i]

		// Cloudinary CDN when configured.
		if h.cld != nil {
			if url, err := h.uploadToCloudinary(c.Request.Context(), file); err == nil && url != "" {
				log.Info().Str("url", url).Msg("Fichier téléversé sur Cloudinary CDN")
				fileURLs = append(fileURLs, url)
				continue
			} else if err != nil {
				log.Error().Err(err).Msg("Échec de l'upload Cloudinary, bascule vers stockage local")
			}
		}

		// Fallback local storage. The name is generated server-side and the
		// extension comes from the sniffed MIME type, never from the client.
		newFilename := fmt.Sprintf("%d_%s%s", time.Now().UnixNano(), uuid.NewString(), ext)
		dst := filepath.Join(h.uploadDir, newFilename)

		if err := c.SaveUploadedFile(file, dst); err != nil {
			response.Error(c, http.StatusInternalServerError, "INTERNAL_ERROR", "Échec d'enregistrement du fichier")
			return
		}

		fileURLs = append(fileURLs, fmt.Sprintf("/uploads/%s", newFilename))
	}

	response.Created(c, "Fichier(s) téléversé(s) avec succès", gin.H{
		"urls": fileURLs,
		"url":  fileURLs[0],
	})
}

// detectedExtension sniffs the file content and returns the canonical
// extension for an allowed type.
func detectedExtension(file *multipart.FileHeader) (string, error) {
	reader, err := file.Open()
	if err != nil {
		return "", fmt.Errorf("lecture impossible")
	}
	defer reader.Close()

	header := make([]byte, 512)
	n, readErr := io.ReadFull(reader, header)
	if readErr != nil && readErr != io.ErrUnexpectedEOF && readErr != io.EOF {
		return "", fmt.Errorf("lecture impossible")
	}

	contentType := http.DetectContentType(header[:n])
	ext, ok := allowedUploadTypes[contentType]
	if !ok {
		return "", fmt.Errorf("type non autorisé (%s)", contentType)
	}
	return ext, nil
}

func (h *UploadHandler) uploadToCloudinary(parent context.Context, file *multipart.FileHeader) (string, error) {
	reader, err := file.Open()
	if err != nil {
		return "", err
	}
	defer reader.Close()

	ctx, cancel := context.WithTimeout(parent, 30*time.Second)
	defer cancel()

	res, err := h.cld.Upload.Upload(ctx, reader, uploader.UploadParams{
		Folder: "flex_uploads",
	})
	if err != nil {
		return "", err
	}
	if res == nil || strings.TrimSpace(res.SecureURL) == "" {
		return "", fmt.Errorf("Cloudinary n'a pas renvoyé d'URL")
	}
	return res.SecureURL, nil
}
