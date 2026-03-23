"""
Management command: publish_article
Drop this file into:  <project>/articulos/management/commands/publish_article.py

Receives a JSON payload from org-django-publish.el and upserts the article,
archiving the previous version first.

Usage (called by the Emacs extension via SSH):
    python manage.py publish_article '<json>'
"""

import json
import sys
from datetime import date
from datetime import datetime

from django.contrib.auth.models import User
from django.core.management.base import BaseCommand, CommandError
from django.utils.text import slugify

from articulos.models import Article, Tag


class Command(BaseCommand):
    help = "Publish or update an article from an org-mode file."

    def add_arguments(self, parser):
        parser.add_argument(
            "payload", nargs="?", type=str,
            help="JSON article payload (omit to read from stdin)"
        )
        parser.add_argument(
            "--stdin", action="store_true",
            help="Read JSON payload from stdin"
        )

    def handle(self, *args, **options):
        if options.get("stdin") or not options.get("payload"):
            raw = sys.stdin.read()
        else:
            raw = options["payload"]
        try:
            data = json.loads(raw)
        except json.JSONDecodeError as e:
            raise CommandError(f"Invalid JSON payload: {e}")

        slug = data.get("slug", "").strip()
        if not slug:
            raise CommandError("Payload missing 'slug'")

        title = data.get("title", "").strip()
        if not title:
            raise CommandError("Payload missing 'title'")

        body = data.get("body", "")
        status_raw = data.get("status", "draft").strip().lower()
        status = Article.Status.PUBLISHED if status_raw == "published" else Article.Status.DRAFT
        is_featured = bool(data.get("featured", False))
        published_str = data.get("published") or str(date.today())
        tag_names = [t.strip() for t in (data.get("tags") or "").split(",") if t.strip()]

        # Default author: first superuser
        author = User.objects.filter(is_superuser=True).first()
        if not author:
            raise CommandError("No superuser found — create one first with createsuperuser")

        # Archive previous version if article already exists
        existing = Article.objects.filter(slug=slug).first()
        if existing:
            self._archive(existing)

        # Resolve / create tags
        tags = []
        for name in tag_names:
            tag, _ = Tag.objects.get_or_create(
                slug=slugify(name),
                defaults={"name": name},
            )
            tags.append(tag)

        # Upsert
        article, created = Article.objects.update_or_create(
            slug=slug,
            defaults={
                "title": title,
                "body": body,
                "status": status,
                "is_featured": is_featured,
                "published_at": published_str,
                "author": author,
            },
        )
        article.tags.set(tags)

        action = "Created" if created else "Updated"
        self.stdout.write(f"{action}: '{title}' [{status}]")


    def _archive(self, article):
        """Save a snapshot of the article before overwriting."""
        try:
            from articulos.models import ArticleRevision
            ArticleRevision.objects.create(
                article=article,
                title=article.title,
                body=article.body,
                status=article.status,
            )
        except ImportError:
            pass  # ArticleRevision model not yet added — skip silently
